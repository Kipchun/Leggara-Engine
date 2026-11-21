#include "Atmosphere.h"

namespace leggara::Atmosphere {

namespace {
constexpr float groundRadius = 6360;   // km
constexpr float atmosphereRadius = 6460;
constexpr float3 rayleigh = float3(5.802f, 13.558f, 33.1f) * 1e-3f;   // per km
constexpr float mieExtinction = 8.396e-3f;
constexpr float3 ozone = float3(0.650f, 1.881f, 0.085f) * 1e-3f;
}  // namespace

float3 transmittance(float3 d, float heightKm) {
    float3 pos{0, groundRadius + heightKm, 0};
    float b = dot(pos, d);
    float groundC = dot(pos, pos) - groundRadius * groundRadius;
    if (b < 0 && b * b - groundC > 0) return {};   // the planet blocks the sun
    float c = dot(pos, pos) - atmosphereRadius * atmosphereRadius;
    float tTop = -b + std::sqrt(b * b - c);

    constexpr int steps = 64;
    float dt = tTop / float(steps);
    float3 opticalDepth{};
    for (int i = 0; i < steps; i++) {
        float3 p = pos + d * ((float(i) + 0.5f) * dt);
        float h = length(p) - groundRadius;
        float mie = mieExtinction * std::exp(-h / 1.2f);
        opticalDepth += (rayleigh * std::exp(-h / 8) + float3::repeating(mie)
                         + ozone * std::max(0.0f, 1 - std::abs(h - 25) / 15)) * dt;
    }
    return {std::exp(-opticalDepth.x), std::exp(-opticalDepth.y), std::exp(-opticalDepth.z)};
}

}  // namespace leggara::Atmosphere
