#pragma once

#include "Math.h"

namespace leggara {

/// CPU copy of the atmosphere model in Sky.slang, for the few values the CPU needs:
/// the color and strength of sunlight after it has passed through the air.
namespace Atmosphere {

/// Sunlight at the top of the atmosphere, in the renderer's light units.
constexpr float sunIntensity = 10;

/// Fraction of sunlight (per RGB channel) that reaches a point `heightKm` above the ground
/// from direction `d`. Low sun goes through more air, so it comes out warmer and dimmer.
float3 transmittance(float3 d, float heightKm = 0.1f);

/// Sunlight reaching the ground (HDR, linear RGB).
inline float3 sunColor(float3 d) { return transmittance(d) * sunIntensity; }

}  // namespace Atmosphere
}  // namespace leggara
