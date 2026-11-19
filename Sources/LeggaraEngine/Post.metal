#include <metal_stdlib>
using namespace metal;

// ===========================================================================
// Auto-exposure: geometric mean luminance of the HDR image, from a 64×64 sample grid.
// One threadgroup of 16×16 threads, each summing the log of 4×4 samples, then a tree reduction.
// ===========================================================================

kernel void average_luminance(texture2d<float, access::read> hdr [[texture(0)]],
                              device float *result [[buffer(0)]],
                              uint tid [[thread_index_in_threadgroup]],
                              uint2 tpos [[thread_position_in_threadgroup]]) {
    threadgroup float partial[256];
    float2 size = float2(hdr.get_width(), hdr.get_height());
    float sum = 0.0f;
    for (int j = 0; j < 4; j++)
    for (int i = 0; i < 4; i++) {
        float2 g = (float2(tpos * 4u + uint2(i, j)) + 0.5f) / 64.0f;
        float3 c = hdr.read(uint2(g * size)).rgb;
        float lum = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
        sum += log(clamp(lum, 1e-4f, 1e4f));
    }
    partial[tid] = sum;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 128; stride > 0; stride >>= 1) {
        if (tid < stride) partial[tid] += partial[tid + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (tid == 0) result[0] = exp(partial[0] / 4096.0f);   // 64 × 64 samples
}

// ===========================================================================
// Tone mapping: exposure, ACES filmic curve (Stephen Hill's fit), sRGB encoding, dither.
// ===========================================================================

struct FullscreenOut {
    float4 position [[position]];
};

vertex FullscreenOut post_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut out;
    out.position = float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
    return out;
}

// ===========================================================================
// Temporal anti-aliasing. The camera is jittered by a different sub-pixel offset every
// frame; this pass blends each new frame into an accumulated history, which averages away
// jagged edges, shimmer and the sampling noise of the ray-marched effects.
//  1. Reproject: find where this pixel was last frame (from its depth) and fetch the history there.
//  2. Clip: limit the history to the range of colors around the pixel this frame, so things
//     that moved or changed don't leave ghost trails.
//  3. Blend: keep ~90% history, take ~10% of the new frame.
// Blending happens on tone-mapped-like values (c / (1 + luma)) so one very bright pixel
// (a sun glint) can't dominate its neighbors.
// ===========================================================================

struct TAAUniforms {
    float4x4 invViewProjection;    // this frame (jittered)
    float4x4 prevViewProjection;   // last frame (without jitter)
    float4 params;                 // x: weight of the new frame, y: 1 if the history is usable,
                                   // zw: this frame's sub-pixel jitter (in render pixels)
};

struct TAAOut {
    float4 history [[color(0)]];   // kept for next frame
    float4 display [[color(1)]];   // what gets tone mapped (rain is drawn on top of this)
};

static float luma(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
static float3 compress(float3 c) { return c / (1.0f + luma(c)); }
static float3 uncompress(float3 c) { return c / max(1.0f - luma(c), 1e-4f); }

static float3 toYCoCg(float3 c) {
    return float3(0.25f * c.r + 0.5f * c.g + 0.25f * c.b,
                  0.5f * c.r - 0.5f * c.b,
                  -0.25f * c.r + 0.5f * c.g - 0.25f * c.b);
}
static float3 fromYCoCg(float3 c) {
    return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
}

// Catmull-Rom history lookup from 5 bilinear taps (the corner taps are dropped): sharper than
// plain bilinear, so the image doesn't soften a little more every frame.
static float3 sampleCatmullRom(texture2d<float> tex, sampler s, float2 uv, float2 size) {
    float2 pos = uv * size;
    float2 t1 = floor(pos - 0.5f) + 0.5f;
    float2 f = pos - t1;
    float2 w0 = f * (-0.5f + f * (1.0f - 0.5f * f));
    float2 w1 = 1.0f + f * f * (-2.5f + 1.5f * f);
    float2 w2 = f * (0.5f + f * (2.0f - 1.5f * f));
    float2 w3 = f * f * (-0.5f + 0.5f * f);
    float2 w12 = w1 + w2;
    float2 t12 = (t1 + w2 / w12) / size;
    float2 t0 = (t1 - 1.0f) / size;
    float2 t3 = (t1 + 2.0f) / size;
    float3 c = tex.sample(s, float2(t12.x, t0.y)).rgb * (w12.x * w0.y)
             + tex.sample(s, float2(t0.x, t12.y)).rgb * (w0.x * w12.y)
             + tex.sample(s, t12).rgb * (w12.x * w12.y)
             + tex.sample(s, float2(t3.x, t12.y)).rgb * (w3.x * w12.y)
             + tex.sample(s, float2(t12.x, t3.y)).rgb * (w12.x * w3.y);
    float w = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return max(c / w, 0.0f);
}

// Pull a color towards the box center until it's inside the box (better than a plain clamp:
// keeps the hue instead of snapping each channel separately).
static float3 clipToBox(float3 c, float3 boxMin, float3 boxMax) {
    float3 center = 0.5f * (boxMax + boxMin);
    float3 extent = 0.5f * (boxMax - boxMin) + 1e-5f;
    float3 offset = c - center;
    float3 ratio = abs(offset / extent);
    float m = max(ratio.x, max(ratio.y, ratio.z));
    return m > 1.0f ? center + offset / m : c;
}

fragment TAAOut taa_fragment(FullscreenOut in [[stage_in]],
                             texture2d<float> current [[texture(0)]],
                             texture2d<float> history [[texture(1)]],
                             depth2d<float, access::read> depth [[texture(2)]],
                             constant TAAUniforms &u [[buffer(0)]]) {
    // This pass runs at screen resolution; the new frame was rendered smaller (temporal upscaling).
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 outSize = float2(history.get_width(), history.get_height());
    float2 renderSize = float2(current.get_width(), current.get_height());
    float2 uv = in.position.xy / outSize;
    int2 pix = int2(uv * renderSize);   // the render pixel this screen pixel falls in
    int2 last = int2(renderSize) - 1;

    // Neighborhood statistics of this frame (3×3 render pixels), in YCoCg.
    float3 m1 = float3(0.0f), m2 = float3(0.0f);
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++) {
        float3 c = toYCoCg(compress(current.read(uint2(clamp(pix + int2(x, y), int2(0), last))).rgb));
        m1 += c;
        m2 += c * c;
    }
    float3 mean = m1 / 9.0f;
    float3 sigma = sqrt(max(m2 / 9.0f - mean * mean, 0.0f));
    // This frame's color at this exact screen position, undoing the jitter (the image was shifted
    // left/down by the jitter, so look that far back).
    float2 unjittered = uv + float2(-u.params.z, u.params.w) / renderSize;
    float3 center = toYCoCg(compress(current.sample(linear, unjittered).rgb));

    // Where was this point last frame? (Sky pixels reproject as points on the far plane.)
    float d = depth.read(uint2(clamp(pix, int2(0), last)));
    float4 world = u.invViewProjection * float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, d, 1.0f);
    float4 prev = u.prevViewProjection * float4(world.xyz / world.w, 1.0f);
    float2 prevUV = float2(prev.x / prev.w * 0.5f + 0.5f, 0.5f - prev.y / prev.w * 0.5f);
    bool valid = u.params.y > 0.5f && prev.w > 0.0f && all(prevUV >= 0.0f) && all(prevUV <= 1.0f);

    float3 result = center;
    if (valid) {
        float3 h = toYCoCg(compress(sampleCatmullRom(history, linear, prevUV, outSize)));
        h = clipToBox(h, mean - 1.25f * sigma, mean + 1.25f * sigma);
        result = mix(h, center, u.params.x);
    }
    float3 color = uncompress(max(fromYCoCg(result), 0.0f));
    TAAOut out;
    out.history = float4(color, 1.0f);
    out.display = float4(color, 1.0f);
    return out;
}

constant float3x3 acesInput = float3x3(float3(0.59719f, 0.07600f, 0.02840f),
                                       float3(0.35458f, 0.90834f, 0.13383f),
                                       float3(0.04823f, 0.01566f, 0.83777f));
constant float3x3 acesOutput = float3x3(float3( 1.60475f, -0.10208f, -0.00327f),
                                        float3(-0.53108f,  1.10813f, -0.07276f),
                                        float3(-0.07367f, -0.00605f,  1.07602f));

static float3 acesFitted(float3 c) {
    c = acesInput * c;
    float3 a = c * (c + 0.0245786f) - 0.000090537f;
    float3 b = c * (0.983729f * c + 0.4329510f) + 0.238081f;
    return saturate(acesOutput * (a / b));
}

static float3 linearToSRGB(float3 c) {
    return select(1.055f * pow(c, 1.0f / 2.4f) - 0.055f, c * 12.92f, c <= 0.0031308f);
}

// ===========================================================================
// Bloom (the "physically based" kind used in current engines): no brightness threshold.
// The HDR image is shrunk in steps (13-tap filter), then rebuilt upwards with a tent filter,
// adding each level back in. Mixed in at a few percent, only things much brighter than their
// surroundings visibly glow.
// ===========================================================================

struct BloomParams {
    float4 source;   // x: 1 on the first downsample (tames single bright pixels), y: upsample radius, zw: 1 / source size
    float4 target;   // xy: 1 / target size
};

static float3 bloomTap(texture2d<float> t, sampler s, float2 uv) {
    return min(t.sample(s, uv).rgb, float3(256.0f));   // cap extreme values before blurring
}

fragment float4 bloom_downsample(FullscreenOut in [[stage_in]],
                                 texture2d<float> src [[texture(0)]],
                                 constant BloomParams &p [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.position.xy * p.target.xy;
    float2 t = p.source.zw;
    float3 a = bloomTap(src, s, uv + t * float2(-2,  2)), b = bloomTap(src, s, uv + t * float2(0,  2)), c = bloomTap(src, s, uv + t * float2(2,  2));
    float3 d = bloomTap(src, s, uv + t * float2(-2,  0)), e = bloomTap(src, s, uv),                     f = bloomTap(src, s, uv + t * float2(2,  0));
    float3 g = bloomTap(src, s, uv + t * float2(-2, -2)), h = bloomTap(src, s, uv + t * float2(0, -2)), i = bloomTap(src, s, uv + t * float2(2, -2));
    float3 j = bloomTap(src, s, uv + t * float2(-1,  1)), k = bloomTap(src, s, uv + t * float2(1,  1));
    float3 l = bloomTap(src, s, uv + t * float2(-1, -1)), m = bloomTap(src, s, uv + t * float2(1, -1));
    // Five overlapping 2×2 boxes: the center one counts half, the four corner ones an eighth each.
    float3 g0 = (j + k + l + m) * 0.25f;
    float3 g1 = (a + b + d + e) * 0.25f, g2 = (b + c + e + f) * 0.25f;
    float3 g3 = (d + e + g + h) * 0.25f, g4 = (e + f + h + i) * 0.25f;
    float3 result;
    if (p.source.x > 0.5f) {
        // First step: weight each box down by its brightness (a softened "Karis average"), so one
        // tiny very bright pixel (a glint) doesn't turn into a flickering blob, while big bright
        // areas like the sun still glow.
        float w0 = 0.5f / (1.0f + luma(g0) / 16.0f), w1 = 0.125f / (1.0f + luma(g1) / 16.0f);
        float w2 = 0.125f / (1.0f + luma(g2) / 16.0f), w3 = 0.125f / (1.0f + luma(g3) / 16.0f);
        float w4 = 0.125f / (1.0f + luma(g4) / 16.0f);
        result = (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / (w0 + w1 + w2 + w3 + w4);
    } else {
        result = g0 * 0.5f + (g1 + g2 + g3 + g4) * 0.125f;
    }
    return float4(result, 1.0f);
}

// Added onto the next larger level (additive blending).
fragment float4 bloom_upsample(FullscreenOut in [[stage_in]],
                               texture2d<float> src [[texture(0)]],
                               constant BloomParams &p [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.position.xy * p.target.xy;
    float2 t = p.source.zw * p.source.y;
    float3 sum = src.sample(s, uv).rgb * 4.0f;
    sum += (src.sample(s, uv + float2(-t.x, 0)).rgb + src.sample(s, uv + float2(t.x, 0)).rgb
          + src.sample(s, uv + float2(0, -t.y)).rgb + src.sample(s, uv + float2(0, t.y)).rgb) * 2.0f;
    sum += src.sample(s, uv + float2(-t.x, -t.y)).rgb + src.sample(s, uv + float2(t.x, -t.y)).rgb
         + src.sample(s, uv + float2(-t.x, t.y)).rgb + src.sample(s, uv + float2(t.x, t.y)).rgb;
    return float4(sum / 16.0f, 1.0f);
}

// ===========================================================================
// Final image: exposure, bloom, color grading, ACES filmic curve, vignette, sRGB, dither.
// ===========================================================================

struct Grading {
    float4 whiteBalance;   // rgb: per-channel gain (warmer / cooler)
    float4 tone;           // x: contrast, y: saturation, z: vignette strength, w: bloom strength
    float4 shadowTint;     // rgb: color multiplied into the shadows
    float4 highlightTint;  // rgb: color multiplied into the highlights; w: number of bloom levels
};

fragment float4 tonemap_fragment(FullscreenOut in [[stage_in]],
                                 texture2d<float, access::read> hdr [[texture(0)]],
                                 texture2d<float> bloom [[texture(1)]],
                                 constant float4 &params [[buffer(0)]],   // x: exposure, y: sharpening, z: night amount
                                 constant Grading &g [[buffer(1)]]) {
    // Light sharpening (unsharp mask on the 4 neighbors) to offset the softness TAA adds.
    int2 p = int2(in.position.xy);
    int2 last = int2(hdr.get_width() - 1, hdr.get_height() - 1);
    float3 center = hdr.read(uint2(p)).rgb;
    float3 around = hdr.read(uint2(clamp(p + int2(1, 0), int2(0), last))).rgb
                  + hdr.read(uint2(clamp(p - int2(1, 0), int2(0), last))).rgb
                  + hdr.read(uint2(clamp(p + int2(0, 1), int2(0), last))).rgb
                  + hdr.read(uint2(clamp(p - int2(0, 1), int2(0), last))).rgb;
    float3 sharpened = center + (center - around * 0.25f) * params.y;
    float3 c = max(sharpened, center * 0.5f);   // never darken a pixel by more than half (halo control)

    // Bloom: each level holds the whole image's light, so average them, then blend in a little.
    float2 uv = in.position.xy / float2(hdr.get_width(), hdr.get_height());
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 glow = bloom.sample(s, uv).rgb / max(g.highlightTint.w, 1.0f);
    c = mix(c, glow, g.tone.w);
    c *= params.x;

    // Night vision: in the dark the eye loses color and shifts towards blue (the Purkinje effect).
    float night = params.z * (1.0f - smoothstep(0.05f, 0.5f, luma(c)));
    c = mix(c, luma(c) * float3(0.62f, 0.78f, 1.08f), night * 0.75f);

    // --- Color grading (on scene light, before the filmic curve) ---
    c *= g.whiteBalance.rgb;
    c = 0.18f * pow(max(c, 1e-6f) / 0.18f, g.tone.x);                    // contrast around mid-grey
    float y = luma(c);
    c = max(mix(float3(y), c, g.tone.y), 0.0f);                          // saturation
    float highlights = smoothstep(0.05f, 1.0f, y);                       // split toning
    c *= mix(g.shadowTint.rgb, g.highlightTint.rgb, highlights);

    c = acesFitted(c);

    // Vignette: corners a little darker, like a real lens.
    float2 d = uv - 0.5f;
    c *= 1.0f - g.tone.z * smoothstep(0.15f, 0.75f, dot(d, d) * 2.0f);

    c = linearToSRGB(c);
    // Half-step dither so smooth sky gradients don't band in 8 bits.
    float n = fract(52.9829189f * fract(dot(in.position.xy, float2(0.06711056f, 0.00583715f))));
    c += (n - 0.5f) / 255.0f;
    return float4(c, 1.0f);
}
