#include <metal_stdlib>
using namespace metal;

// ===========================================================================
// Procedural terrain materials, generated once at startup into two texture arrays:
//   albedo  (rgba8): surface color as it looks on screen (sRGB)
//   surface (rgba8): xy = bump direction (the slope of the height, as a normal), z = roughness, w = height
// Layers: 0 grass, 1 rock, 2 sand, 3 pebbly dirt, 4 snow, 5 wet sand.
// These are the fallbacks: TerrainTextures.swift overwrites the layers it has photographed
// texture sets for (all but dirt), with ambient occlusion in albedo.a.
// Everything is built from noise that repeats exactly across the texture, so it tiles seamlessly.
// ===========================================================================

static float2 hash22(int2 c) {
    uint2 v = as_type<uint2>(c) * uint2(1597334673u, 3812015801u);
    uint n = (v.x ^ v.y) * 1597334673u;
    uint m = (n ^ (n >> 15)) * 2654435761u;
    return float2(float(n), float(m)) * (1.0f / 4294967295.0f);
}

static int2 wrap2(int2 c, int period) { return ((c % period) + period) % period; }

// Gradient noise that repeats every `period` cells across uv 0...1.
static float pnoise(float2 uv, int period) {
    float2 p = uv * float(period);
    float2 i = floor(p), f = p - i;
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    int2 c = int2(i);
    float r[4];
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        float a = hash22(wrap2(c + o, period)).x * 2.0f * M_PI_F;
        r[k] = dot(float2(cos(a), sin(a)), f - float2(o));
    }
    return mix(mix(r[0], r[1], u.x), mix(r[2], r[3], u.x), u.y);   // about -0.7...0.7
}

// Layered noise, 0...1 (roughly), starting at `period` cells and doubling.
static float pfbm(float2 uv, int period, int octaves) {
    float sum = 0.0f, amp = 0.5f, norm = 0.0f;
    for (int i = 0; i < octaves; i++) {
        sum += amp * pnoise(uv, period);
        norm += amp;
        amp *= 0.5f;
        period *= 2;
    }
    return saturate(sum / norm * 0.9f + 0.5f);
}

// Cellular noise: distance to the nearest (x) and second-nearest (y) feature point, in cells.
static float2 pworley(float2 uv, int period) {
    float2 p = uv * float(period);
    float2 i = floor(p), f = p - i;
    int2 c = int2(i);
    float f1 = 8.0f, f2 = 8.0f;
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++) {
        int2 o = int2(x, y);
        float d = length(float2(o) + hash22(wrap2(c + o, period)) - f);
        if (d < f1) { f2 = f1; f1 = d; } else if (d < f2) { f2 = d; }
    }
    return float2(f1, f2);
}

// Height (0...1) of each material, plus its color and roughness.
static float materialAt(uint layer, float2 uv, thread float3 &albedo, thread float &roughness) {
    const float tau = 2.0f * M_PI_F;
    switch (layer) {
    case 0: {   // Grass: clumps of blades. (Dry patches come from large-scale noise in the
                //  terrain shader instead: patches baked in here would repeat with the texture.)
        float clumps = pfbm(uv, 24, 4);
        float blades = pfbm(uv, 160, 2);
        float h = 0.55f * clumps + 0.45f * blades;
        albedo = mix(float3(0.22f, 0.30f, 0.11f), float3(0.32f, 0.41f, 0.17f), h);
        roughness = 0.85f;
        return h;
    }
    case 1: {   // Rock: cracked blocks with sedimentary bands
        float2 w = pworley(uv, 7);
        float cracks = smoothstep(0.0f, 0.12f, w.y - w.x);   // 0 in a crack
        float base = pfbm(uv, 6, 6);
        float strata = 0.5f + 0.5f * sin((uv.y * 10.0f + base * 1.5f) * tau);
        float h = base * 0.5f + cracks * 0.35f + strata * 0.15f;
        albedo = mix(float3(0.33f, 0.31f, 0.29f), float3(0.55f, 0.52f, 0.48f), base);
        albedo = mix(albedo, float3(0.52f, 0.45f, 0.38f), strata * 0.3f);
        albedo *= mix(0.55f, 1.0f, cracks);
        roughness = mix(0.92f, 0.7f, cracks);
        return h;
    }
    case 2: {   // Sand: wind ripples and fine grain
        // Ripples bend and fade in and out, rather than running in perfect parallel lines.
        float warp = pfbm(uv, 4, 3) * 2.0f + pfbm(uv, 8, 2) * 0.6f;
        float ripples = 0.5f + 0.5f * sin((uv.x * 14.0f + uv.y * 3.0f + warp) * tau);
        ripples *= smoothstep(0.35f, 0.75f, pfbm(uv, 3, 3));
        float grain = pfbm(uv, 256, 1);
        float h = ripples * 0.35f + grain * 0.4f + pfbm(uv, 12, 3) * 0.25f;
        albedo = float3(0.74f, 0.66f, 0.48f) * (0.9f + 0.2f * grain) * (0.97f + 0.04f * ripples);
        roughness = 0.92f;
        return h;
    }
    case 3: {   // Dirt: brown soil with grey pebbles
        float2 w = pworley(uv, 20);
        float pebble = 1.0f - smoothstep(0.15f, 0.45f, w.x);
        float soil = pfbm(uv, 16, 4);
        float h = pebble * 0.7f + soil * 0.3f;
        albedo = mix(float3(0.33f, 0.27f, 0.19f) * (0.85f + 0.3f * soil), float3(0.44f, 0.41f, 0.36f), pebble * 0.7f);
        roughness = mix(0.88f, 0.6f, pebble);
        return h;
    }
    case 5: {   // Wet sand: darker, smoother sand
        float grain = pfbm(uv, 256, 1);
        float h = grain * 0.5f + pfbm(uv, 12, 3) * 0.5f;
        albedo = float3(0.46f, 0.40f, 0.30f) * (0.9f + 0.2f * grain);
        roughness = 0.5f;
        return h;
    }
    default: {  // Snow: soft drifts with a little fine texture
        float drifts = pfbm(uv, 4, 5);
        float fine = pfbm(uv, 128, 2);
        float h = drifts * 0.8f + fine * 0.2f;
        albedo = float3(0.90f, 0.93f, 0.97f) * (0.94f + 0.06f * drifts);
        roughness = 0.45f;
        return h;
    }
    }
}

constant float bumpStrength[6] = { 3.0f, 5.0f, 1.2f, 3.0f, 1.5f, 0.8f };

kernel void generate_material(texture2d_array<float, access::write> albedoOut [[texture(0)]],
                              texture2d_array<float, access::write> surfaceOut [[texture(1)]],
                              uint3 gid [[thread_position_in_grid]]) {
    uint size = albedoOut.get_width();
    if (gid.x >= size || gid.y >= size) return;
    uint layer = gid.z;
    float2 uv = (float2(gid.xy) + 0.5f) / float(size);
    float e = 1.0f / float(size);

    float3 albedo; float roughness;
    float h = materialAt(layer, uv, albedo, roughness);

    // Bump direction from the height's slope (one texel each way, wrapping around).
    float3 tmpA; float tmpR;
    float hx0 = materialAt(layer, fract(uv - float2(e, 0)), tmpA, tmpR);
    float hx1 = materialAt(layer, fract(uv + float2(e, 0)), tmpA, tmpR);
    float hy0 = materialAt(layer, fract(uv - float2(0, e)), tmpA, tmpR);
    float hy1 = materialAt(layer, fract(uv + float2(0, e)), tmpA, tmpR);
    float s = bumpStrength[layer];
    float3 n = normalize(float3(-(hx1 - hx0) * 0.5f * s * 10.0f, -(hy1 - hy0) * 0.5f * s * 10.0f, 1.0f));

    albedoOut.write(float4(albedo, 1.0f), gid.xy, layer);
    surfaceOut.write(float4(n.xy * 0.5f + 0.5f, roughness, h), gid.xy, layer);
}
