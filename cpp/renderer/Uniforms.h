#pragma once

// Uniform structs shared with the shaders, in one place. Each must match its Slang struct field
// for field (named in the comment above it). Only float4 and float4x4 fields, so the layout is
// the same in C++, Metal and (later) Vulkan with no padding surprises.

#include <cstdint>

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

/// `TerrainUniforms` in Shaders/Terrain.slang.
struct TerrainUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;
    float4 lightDirection;   // direction towards the sun
    float4 params;           // x: vertices per side, y: meters per cell, z: water level, w: cloud shadow map half extent
    float4 sunColor;         // rgb: sunlight reaching the ground (HDR, linear)
    float4 weather;          // x: wetness, y: sun scale, z: ambient scale, w: haze density
    float4 flash;            // xyz: lightning position, w: flash intensity
};

/// `ShadowUniforms` in Terrain.slang, Vegetation.slang and Water.slang (the same in all three).
struct ShadowUniforms {
    float4x4 cascades[3];   // world -> sun clip space, nearest cascade first
    float4 splits;          // xyz: far distance of each cascade (m)
    float4 texel;           // xyz: world size of one shadow texel in each cascade (m)
};

/// `CloudUniforms` in Shaders/Clouds.slang.
struct CloudUniforms {
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz
    float4 sunDirection;     // xyz, towards the sun
    float4 layer;            // x: cloud base (m), y: cloud top (m), z: coverage 0...1, w: time (s)
    float4 targetInfo;       // xy: cloud target size in pixels, zw: scale from cloud pixels to depth pixels
    float4 weather;          // x: rain 0...1, y: cloud brightness, z: extinction scale, w: lightning flash
    float4 flashPosition;    // xyz: lightning position, w: haze density
    float4 sunColor;         // rgb: sunlight at the ground (HDR, linear), w: cloud shadow map half extent
    float4 terrain;          // x: terrain half size, y: meters per cell, z: haze scattering for light shafts, w: frame index
};

/// `WaterUniforms` in Shaders/Water.slang.
struct WaterUniforms {
    float4x4 viewProjection;
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 sunDirection;     // xyz: towards the sun, w: water level (m)
    float4 sunColor;         // rgb: sunlight at the ground (HDR, linear), w: haze density
    float4 weather;          // x: rain, y: sun scale, z: ambient scale, w: lightning flash
    float4 params;           // x: cloud shadow map half extent, y: terrain half size, z: wave energy, w: meters per heightmap cell
};

/// `VegetationUniforms` in Shaders/Vegetation.slang.
struct VegetationUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 sunDirection;     // xyz: towards the sun, w: water level
    float4 sunColor;         // rgb: sunlight at the ground, w: sun scale (weather)
    float4 terrain;          // x: terrain half size, y: meters per cell, z: cloud shadow half extent, w: ambient scale
    float4 wind;             // xy: wind direction, z: wind strength, w: haze density
};

/// `TreeType` in Shaders/Vegetation.slang: what the placement, culling and drawing of a tree
/// type need to know about it (one per type, in a buffer indexed by the type).
struct TreeTypeInfo {
    float4 shape;      // x: height (m), y: height of the crown's middle, z: crown radius, w: bounding radius around (0, x / 2, 0)
    float4 leafTint;   // rgb: leaf color (sRGB), multiplied with the leaf texture
    float4 barkTint;   // rgb: bark color (sRGB)
    float4 habitat;    // chance per candidate in: x forest, y forest edge, z meadow, w open ground
    float4 size;       // x, y: scale range, z: how deep the foot sits in the ground (m), w: max distance (m, 0: no limit)
    float4 extra;      // x: layer (0 canopy, 1 understory), y, z: distances (m) to the simpler meshes
};

/// `WeatherUniforms` in Shaders/Weather.slang.
struct WeatherUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 rain;             // x: intensity 0...1, y: half size of the box of drops around the camera, z: cloud base, w: water level
    float4 light;            // rgb: light color on drops, w: lightning flash
};

/// `TAAUniforms` in Shaders/Post.slang.
struct TAAUniforms {
    float4x4 invViewProjection;    // this frame (jittered)
    float4x4 prevViewProjection;   // last frame (without jitter)
    float4 params;                 // x: weight of the new frame, y: 1 if the history is usable,
                                   // zw: this frame's sub-pixel jitter (in render pixels)
};

/// `BloomParams` in Shaders/Post.slang.
struct BloomParams {
    float4 source;   // x: 1 on the first downsample (tames single bright pixels), y: upsample radius, zw: 1 / source size
    float4 target;   // xy: 1 / target size
};

/// Integer parameters some compute passes take (uint4 in the shaders).
struct alignas(16) uint4 {
    uint32_t x = 0, y = 0, z = 0, w = 0;
};

static_assert(sizeof(TerrainUniforms) == 64 + 6 * 16, "TerrainUniforms must match Terrain.slang");
static_assert(sizeof(ShadowUniforms) == 3 * 64 + 2 * 16, "ShadowUniforms must match the shaders");
static_assert(sizeof(CloudUniforms) == 64 + 8 * 16, "CloudUniforms must match Clouds.slang");
static_assert(sizeof(WaterUniforms) == 2 * 64 + 5 * 16, "WaterUniforms must match Water.slang");
static_assert(sizeof(VegetationUniforms) == 64 + 5 * 16, "VegetationUniforms must match Vegetation.slang");
static_assert(sizeof(TreeTypeInfo) == 6 * 16, "TreeTypeInfo must match Vegetation.slang");
static_assert(sizeof(WeatherUniforms) == 64 + 3 * 16, "WeatherUniforms must match Weather.slang");
static_assert(sizeof(TAAUniforms) == 2 * 64 + 16, "TAAUniforms must match Post.slang");
static_assert(sizeof(BloomParams) == 2 * 16, "BloomParams must match Post.slang");

static_assert(sizeof(SkyUniforms) == 64 + 7 * 16, "SkyUniforms must match Sky.slang");
static_assert(sizeof(TonemapParams) == 16, "TonemapParams must be one float4");
static_assert(sizeof(Grading) == 4 * 16, "Grading must match Post.slang");

}  // namespace leggara
