#include "_Common.slang"

// ===========================================================================
// Auto-exposure: geometric mean luminance of the HDR image, from a 64×64 sample grid.
// One threadgroup of 16×16 threads, each summing the log of 4×4 samples, then a tree reduction.
// ===========================================================================

Texture2D<float4> hdr : register(t0);
RWStructuredBuffer<float> result : register(u0);
groupshared float partial[256];

[shader("compute")] [numthreads(16, 16, 1)]
// (The thread position is declared uint3: with uint2, Slang computes SV_GroupIndex from a
// third component that doesn't exist.)
void average_luminance(uint tid : SV_GroupIndex, uint3 tpos3 : SV_GroupThreadID) {
    uint2 tpos = tpos3.xy;
    float2 size = float2(textureSize(hdr));
    float sum = 0.0f;
    for (int j = 0; j < 4; j++)
    for (int i = 0; i < 4; i++) {
        float2 g = (float2(tpos * 4u + uint2(i, j)) + 0.5f) / 64.0f;
        float3 c = hdr[uint2(g * size)].rgb;
        float lum = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
        sum += log(clamp(lum, 1e-4f, 1e4f));
    }
    partial[tid] = sum;
    GroupMemoryBarrierWithGroupSync();
    for (uint stride = 128; stride > 0; stride >>= 1) {
        if (tid < stride) partial[tid] += partial[tid + stride];
        GroupMemoryBarrierWithGroupSync();
    }
    if (tid == 0) result[0] = exp(partial[0] / 4096.0f);   // 64 × 64 samples
}

// ===========================================================================
// Tone mapping: exposure, AgX filmic curve, sRGB encoding, dither.
// ===========================================================================

struct FullscreenOut {
    float4 position : SV_Position;
};

[shader("vertex")]
FullscreenOut post_vertex(uint vid : SV_VertexID) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut o;
    o.position = float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
    return o;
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

ConstantBuffer<TAAUniforms> taa : register(b0);
Texture2D<float4> current : register(t0);
Texture2D<float4> history : register(t1);
Texture2D<float> depth : register(t2);

struct TAAOut {
    float4 history : SV_Target0;   // kept for next frame
    float4 display : SV_Target1;   // what gets tone mapped (rain is drawn on top of this)
};

float luma(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
float3 compress(float3 c) { return c / (1.0f + luma(c)); }
float3 uncompress(float3 c) { return c / max(1.0f - luma(c), 1e-4f); }

float3 toYCoCg(float3 c) {
    return float3(0.25f * c.r + 0.5f * c.g + 0.25f * c.b,
                  0.5f * c.r - 0.5f * c.b,
                  -0.25f * c.r + 0.5f * c.g - 0.25f * c.b);
}
float3 fromYCoCg(float3 c) {
    return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
}

// Catmull-Rom history lookup from 5 bilinear taps (the corner taps are dropped): sharper than
// plain bilinear, so the image doesn't soften a little more every frame.
float3 sampleCatmullRom(Texture2D<float4> tex, SamplerState s, float2 uv, float2 size) {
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
    float3 c = tex.Sample(s, float2(t12.x, t0.y)).rgb * (w12.x * w0.y)
             + tex.Sample(s, float2(t0.x, t12.y)).rgb * (w0.x * w12.y)
             + tex.Sample(s, t12).rgb * (w12.x * w12.y)
             + tex.Sample(s, float2(t3.x, t12.y)).rgb * (w3.x * w12.y)
             + tex.Sample(s, float2(t12.x, t3.y)).rgb * (w12.x * w3.y);
    float w = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return max(c / w, 0.0f);
}

// Pull a color towards the box center until it's inside the box (better than a plain clamp:
// keeps the hue instead of snapping each channel separately).
float3 clipToBox(float3 c, float3 boxMin, float3 boxMax) {
    float3 center = 0.5f * (boxMax + boxMin);
    float3 extent = 0.5f * (boxMax - boxMin) + 1e-5f;
    float3 offset = c - center;
    float3 ratio = abs(offset / extent);
    float m = max(ratio.x, max(ratio.y, ratio.z));
    return m > 1.0f ? center + offset / m : c;
}

[shader("fragment")]
TAAOut taa_fragment(FullscreenOut i) {
    // This pass runs at screen resolution; the new frame was rendered smaller (temporal upscaling).
    float2 outSize = float2(textureSize(history));
    float2 renderSize = float2(textureSize(current));
    float2 uv = i.position.xy / outSize;
    int2 pix = int2(uv * renderSize);   // the render pixel this screen pixel falls in
    int2 last = int2(renderSize) - 1;

    // Neighborhood statistics of this frame (3×3 render pixels), in YCoCg.
    float3 m1 = float3(0.0f), m2 = float3(0.0f);
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++) {
        float3 c = toYCoCg(compress(current[uint2(clamp(pix + int2(x, y), int2(0), last))].rgb));
        m1 += c;
        m2 += c * c;
    }
    float3 mean = m1 / 9.0f;
    float3 sigma = sqrt(max(m2 / 9.0f - mean * mean, 0.0f));
    // This frame's color at this exact screen position, undoing the jitter (the image was shifted
    // left/down by the jitter, so look that far back).
    float2 unjittered = uv + float2(-taa.params.z, taa.params.w) / renderSize;
    float3 center = toYCoCg(compress(current.Sample(linearClamp, unjittered).rgb));

    // Where was this point last frame? (Sky pixels reproject as points on the far plane.)
    float d = depth[uint2(clamp(pix, int2(0), last))];
    float4 world = mul(taa.invViewProjection, float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, d, 1.0f));
    float4 prev = mul(taa.prevViewProjection, float4(world.xyz / world.w, 1.0f));
    float2 prevUV = float2(prev.x / prev.w * 0.5f + 0.5f, 0.5f - prev.y / prev.w * 0.5f);
    bool valid = taa.params.y > 0.5f && prev.w > 0.0f && all(prevUV >= 0.0f) && all(prevUV <= 1.0f);

    float3 result = center;
    if (valid) {
        float3 h = toYCoCg(compress(sampleCatmullRom(history, linearClamp, prevUV, outSize)));
        h = clipToBox(h, mean - 1.25f * sigma, mean + 1.25f * sigma);
        result = lerp(h, center, taa.params.x);
    }
    float3 color = uncompress(max(fromYCoCg(result), 0.0f));
    TAAOut o;
    o.history = float4(color, 1.0f);
    o.display = float4(color, 1.0f);
    return o;
}

// Filmic curve: AgX (Troy Sobotka's, with Benjamin Wrensch's polynomial fit of its contrast
// curve). It replaced the ACES fit, whose toe crushed everything below about a twentieth of
// mid-grey to black: shadows under trees came out as black holes, ~18 times darker than the
// sunlit grass beside them where the scene light differs ~6 times. AgX keeps detail in the
// shadows, and bright, saturated light (the sun, sunlit clouds) fades towards white the way film
// does instead of turning into flat, oversaturated patches.
// The matrices are written column by column (as MSL's constructor takes them); Slang's constructor
// takes rows, so they're applied as mul(c, M), which gives the same column-vector product.
static const float3x3 agxInset = float3x3(float3(0.842479062253094f, 0.0423282422610123f, 0.0423756549057051f),
                                          float3(0.0784335999999992f, 0.878468636469772f, 0.0784336f),
                                          float3(0.0792237451477643f, 0.0791661274605434f, 0.879142973793104f));
static const float3x3 agxOutset = float3x3(float3(1.19687900512017f, -0.0528968517574562f, -0.0529716355144438f),
                                           float3(-0.0980208811401368f, 1.15190312990417f, -0.0980434501171241f),
                                           float3(-0.0990297440797205f, -0.0989611768448433f, 1.15107367264116f));

float3 agxContrast(float3 x) {
    float3 x2 = x * x, x4 = x2 * x2;
    return 15.5f * x4 * x2 - 40.14f * x4 * x + 31.96f * x4 - 6.868f * x2 * x + 0.4298f * x2 + 0.1191f * x - 0.00232f;
}

// Scene light in, linear display light out.
float3 agxFilmic(float3 c) {
    const float minEv = -12.47393f, maxEv = 4.026069f;
    c = mul(max(c, 1e-10f), agxInset);
    c = (clamp(log2(c), minEv, maxEv) - minEv) / (maxEv - minEv);
    c = agxContrast(c);
    // A gentle "punchy" look: AgX on its own is deliberately flat.
    c = pow(max(c, 0.0f), 1.25f);
    float y = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
    c = y + 1.1f * (c - y);   // more pushes greens' blue to zero: neon lime grass
    c = mul(c, agxOutset);
    return pow(saturate(c), 2.2f);
}

float3 linearToSRGB(float3 c) {
    return select(c <= 0.0031308f, c * 12.92f, 1.055f * pow(c, 1.0f / 2.4f) - 0.055f);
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

ConstantBuffer<BloomParams> bloomParams : register(b0);
Texture2D<float4> src : register(t0);

float3 bloomTap(Texture2D<float4> t, SamplerState s, float2 uv) {
    return min(t.Sample(s, uv).rgb, float3(256.0f));   // cap extreme values before blurring
}

[shader("fragment")]
float4 bloom_downsample(FullscreenOut input) : SV_Target {
    BloomParams p = bloomParams;
    SamplerState s = linearClamp;
    float2 uv = input.position.xy * p.target.xy;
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
[shader("fragment")]
float4 bloom_upsample(FullscreenOut input) : SV_Target {
    BloomParams p = bloomParams;
    SamplerState s = linearClamp;
    float2 uv = input.position.xy * p.target.xy;
    float2 t = p.source.zw * p.source.y;
    float3 sum = src.Sample(s, uv).rgb * 4.0f;
    sum += (src.Sample(s, uv + float2(-t.x, 0)).rgb + src.Sample(s, uv + float2(t.x, 0)).rgb
          + src.Sample(s, uv + float2(0, -t.y)).rgb + src.Sample(s, uv + float2(0, t.y)).rgb) * 2.0f;
    sum += src.Sample(s, uv + float2(-t.x, -t.y)).rgb + src.Sample(s, uv + float2(t.x, -t.y)).rgb
         + src.Sample(s, uv + float2(-t.x, t.y)).rgb + src.Sample(s, uv + float2(t.x, t.y)).rgb;
    return float4(sum / 16.0f, 1.0f);
}

// ===========================================================================
// Final image: exposure, bloom, color grading, AgX filmic curve, vignette, sRGB, dither.
// ===========================================================================

struct Grading {
    float4 whiteBalance;   // rgb: per-channel gain (warmer / cooler)
    float4 tone;           // x: contrast, y: saturation, z: vignette strength, w: bloom strength
    float4 shadowTint;     // rgb: color multiplied into the shadows
    float4 highlightTint;  // rgb: color multiplied into the highlights; w: number of bloom levels
};

ConstantBuffer<float4> params : register(b0);   // x: exposure, y: sharpening, z: night amount
ConstantBuffer<Grading> g : register(b1);
Texture2D<float4> bloom : register(t1);

[shader("fragment")]
float4 tonemap_fragment(FullscreenOut i) : SV_Target {
    // Light sharpening (unsharp mask on the 4 neighbors) to offset the softness TAA adds.
    int2 p = int2(i.position.xy);
    int2 last = int2(textureSize(hdr)) - 1;
    float3 center = hdr[uint2(p)].rgb;
    float3 around = hdr[uint2(clamp(p + int2(1, 0), int2(0), last))].rgb
                  + hdr[uint2(clamp(p - int2(1, 0), int2(0), last))].rgb
                  + hdr[uint2(clamp(p + int2(0, 1), int2(0), last))].rgb
                  + hdr[uint2(clamp(p - int2(0, 1), int2(0), last))].rgb;
    float3 sharpened = center + (center - around * 0.25f) * params.y;
    float3 c = max(sharpened, center * 0.5f);   // never darken a pixel by more than half (halo control)

    // Bloom: each level holds the whole image's light, so average them, then blend in a little.
    float2 uv = i.position.xy / float2(textureSize(hdr));
    float3 glow = bloom.Sample(linearClamp, uv).rgb / max(g.highlightTint.w, 1.0f);
    c = lerp(c, glow, g.tone.w);
    c *= params.x;

    // Night vision: in the dark the eye loses color and shifts towards blue (the Purkinje effect).
    float night = params.z * (1.0f - smoothstep(0.05f, 0.5f, luma(c)));
    c = lerp(c, luma(c) * float3(0.62f, 0.78f, 1.08f), night * 0.75f);

    // --- Color grading (on scene light, before the filmic curve) ---
    c *= g.whiteBalance.rgb;
    c = 0.18f * pow(max(c, 1e-6f) / 0.18f, g.tone.x);                    // contrast around mid-grey
    float y = luma(c);
    c = max(lerp(float3(y), c, g.tone.y), 0.0f);                          // saturation
    float highlights = smoothstep(0.05f, 1.0f, y);                       // split toning
    c *= lerp(g.shadowTint.rgb, g.highlightTint.rgb, highlights);

    c = agxFilmic(c);

    // Vignette: corners a little darker, like a real lens.
    float2 d = uv - 0.5f;
    c *= 1.0f - g.tone.z * smoothstep(0.15f, 0.75f, dot(d, d) * 2.0f);

    c = linearToSRGB(c);
    // Half-step dither so smooth sky gradients don't band in 8 bits.
    float n = frac(52.9829189f * frac(dot(i.position.xy, float2(0.06711056f, 0.00583715f))));
    c += (n - 0.5f) / 255.0f;
    return float4(c, 1.0f);
}
