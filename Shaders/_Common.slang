// Shared by every shader file (#include "_Common.slang"). Files starting with "_" are includes,
// not compiled on their own.

#pragma once

static const float M_PI_F = 3.14159265358979f;

// The sampler table: the app binds these at the same slots in every stage, with every encoder
// (SamplerTable in ShaderSupport.swift). Keep the two in step.
SamplerState linearClamp : register(s0);
SamplerState linearRepeat : register(s1);
SamplerState skySampler : register(s2);                       // repeats around (u), clamps at the poles (v)
SamplerComparisonState shadowCompareSampler : register(s3);   // linear, clamp, passes when ref <= stored depth
SamplerState anisoRepeat : register(s4);                      // mipmapped, 4× anisotropic
SamplerState anisoClamp : register(s5);                       // mipmapped, 4× anisotropic

// MSL's atomic_fetch_add_explicit(&x, v, relaxed): adds v and returns the old value.
uint atomicAdd(RWStructuredBuffer<uint> buffer, uint index, uint value) {
    uint old;
    InterlockedAdd(buffer[index], value, old);
    return old;
}

// Size of mip level 0 (MSL's get_width() / get_height()).
uint2 textureSize(Texture2D<float4> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }
uint2 textureSize(Texture2D<float> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }
uint2 textureSize(Texture2D<float2> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }
uint2 textureSize(WTexture2D<float4> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }
uint2 textureSize(WTexture2D<float> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }
uint2 textureSize(WTexture2D<float2> t) { uint w, h; t.GetDimensions(w, h); return uint2(w, h); }

static const float INFINITY = asfloat(0x7f800000u);

// How much of the view between the camera and a point is hidden by haze (0 = clear, 1 = only
// haze), for haze whose density is `density` (per meter) at height 0 and halves every ~140 m
// higher up. Valleys and the far shore fade into the air while mountain tops seen from above
// stay clearer, which is what gives the landscape its sense of depth. The exponential height
// falloff integrates exactly along a straight ray, so this is cheap.
static const float HAZE_HEIGHT = 200.0f;   // meters for the density to fall to 1/e
float hazeAmount(float3 camera, float3 p, float density) {
    float dist = distance(camera, p);
    float y0 = max(camera.y, 0.0f) / HAZE_HEIGHT, y1 = max(p.y, 0.0f) / HAZE_HEIGHT;
    float dy = y1 - y0;
    // Average of exp(-y) along the ray; for a level ray the plain value.
    float average = abs(dy) > 1e-3f ? (exp(-y0) - exp(-y1)) / dy : exp(-y0);
    return 1.0f - exp(-density * dist * average);
}

// --- Meadow color, shared by the terrain and the grass blades ----------------
// The average color of the grass material (linear). The photographed texture is recolored to
// this when it loads (colorTarget in TerrainTextures.cpp: keep the two the same).
static const float3 MEADOW_ALBEDO = float3(0.085f, 0.12f, 0.042f);

// The meadow's large-scale color on top of the material: a deeper green higher up, dry
// yellow-brown patches, gentle brightness variation. `macro` and `macro2` are the noise
// texture's red channel at xz / 230 (slice 0.37) and xz / 61 (slice 0.71). The terrain applies it
// to the grass material, and each grass blade takes it for its root color, so blades are the
// color of the ground they grow from and a field fades into the bare terrain with no seam.
float3 meadowShade(float h, float macro, float macro2) {
    // (Blue kept lowest: a bluish factor turned the hillsides a grey putty color.)
    float3 c = lerp(float3(1.0f), float3(0.70f, 0.80f, 0.55f), smoothstep(45.0f, 110.0f, h));
    float dry = smoothstep(0.62f, 0.9f, macro2 * 0.6f + macro * 0.5f);
    c = lerp(c, c * float3(1.45f, 1.15f, 0.8f), dry * 0.6f);
    return c * (0.85f + 0.3f * macro);
}

// The forest floor under the canopy: darker, browner (needles).
float3 forestFloor(float forest) { return lerp(float3(1.0f), float3(0.55f, 0.48f, 0.40f), forest * 0.8f); }
