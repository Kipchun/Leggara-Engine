#pragma once

// Uniform structs shared with the shaders, in one place. Each must match its Slang struct field
// for field (named in the comment above it). Only float4 and float4x4 fields, so the layout is
// the same in C++, Metal and (later) Vulkan with no padding surprises. As passes are ported in
// phase 3, their structs move here from Renderer.swift.

#include "../sim/Math.h"

namespace leggara {

/// `SkyUniforms` in Shaders/Sky.slang.
struct SkyUniforms {
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz (m)
    float4 sunDirection;     // xyz: towards the sun, w: sun disk visibility 0...1
    float4 sunColor;         // rgb: sunlight reaching the ground (after the atmosphere)
    float4 weather;          // x: overcast 0...1, y: overcast sky radiance, z: lightning flash, w: sun intensity
    float4 moonDirection;    // xyz: towards the moon, w: moon intensity
    float4 night;            // x: star visibility, y: sky rotation (rad), z: moon disk visibility, w: time (s)
    float4 moonPhase;        // x: lit fraction of the moon (0 new ... 1 full)
};

/// `params` in tonemap_fragment (Shaders/Post.slang).
struct TonemapParams {
    float exposure = 1;
    float sharpening = 0;
    float nightAmount = 0;
    float unused = 0;
};

/// `Grading` in Shaders/Post.slang.
struct Grading {
    float4 whiteBalance;    // rgb: per-channel gain (warmer / cooler)
    float4 tone;            // x: contrast, y: saturation, z: vignette strength, w: bloom strength
    float4 shadowTint;      // rgb: color multiplied into the shadows
    float4 highlightTint;   // rgb: color multiplied into the highlights; w: number of bloom levels
};

static_assert(sizeof(SkyUniforms) == 64 + 7 * 16, "SkyUniforms must match Sky.slang");
static_assert(sizeof(TonemapParams) == 16, "TonemapParams must be one float4");
static_assert(sizeof(Grading) == 4 * 16, "Grading must match Post.slang");

}  // namespace leggara
