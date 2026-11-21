#pragma once

#include "Math.h"

namespace leggara {

/// A camera that orbits around a target point.
class OrbitCamera {
public:
    float3 target;
    float distance;
    float yaw;     // radians, around world Y
    float pitch;   // radians, up/down tilt

    static constexpr float minDistance = 5;
    static constexpr float maxDistance = 4000;

    OrbitCamera() { reset(); }

    float4x4 viewMatrix() const;
    /// Camera position in world space.
    float3 position() const;

    /// Rotate around the target. Deltas are in screen points.
    void orbit(float dx, float dy);
    /// Slide the target in the camera's view plane. Deltas are in screen points.
    void pan(float dx, float dy);
    /// Multiply the distance by `factor` (< 1 moves closer).
    void zoom(float factor);
    void reset();

private:
    // Starting view: looking at the middle of the terrain from above one corner.
    static constexpr float3 defaultTarget{0, 30, 0};
    static constexpr float defaultDistance = 1400;
    static constexpr float defaultYaw = 0.6f;
    static constexpr float defaultPitch = 0.6f;
    static constexpr float maxPitch = kPi / 2 - 0.01f;

    float4x4 rotation() const;
};

}  // namespace leggara
