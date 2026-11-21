#include "Camera.h"

namespace leggara {

float4x4 OrbitCamera::rotation() const {
    return float4x4::rotation(pitch, {1, 0, 0}) * float4x4::rotation(yaw, {0, 1, 0});
}

float4x4 OrbitCamera::viewMatrix() const {
    return float4x4::translation({0, 0, -distance}) * rotation() * float4x4::translation(-target);
}

float3 OrbitCamera::position() const {
    float4 back = rotation().transposed().columns[2];   // camera's +Z axis in world space
    return target + back.xyz() * distance;
}

void OrbitCamera::orbit(float dx, float dy) {
    yaw += dx * 0.01f;
    pitch = std::min(std::max(pitch + dy * 0.01f, -maxPitch), maxPitch);
}

void OrbitCamera::pan(float dx, float dy) {
    float4x4 inv = rotation().transposed();   // inverse of a pure rotation
    float3 right = inv.columns[0].xyz();
    float3 up = inv.columns[1].xyz();
    float scale = distance * 0.0015f;
    target += (-right * dx + up * dy) * scale;
}

void OrbitCamera::zoom(float factor) {
    distance = std::min(std::max(distance * factor, minDistance), maxDistance);
}

void OrbitCamera::reset() {
    target = defaultTarget;
    distance = defaultDistance;
    yaw = defaultYaw;
    pitch = defaultPitch;
}

}  // namespace leggara
