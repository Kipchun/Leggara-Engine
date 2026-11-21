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
