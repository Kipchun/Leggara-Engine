#pragma once

#include <functional>
#include <initializer_list>
#include <utility>
#include <vector>

#include "Math.h"

namespace leggara {

/// Must match `BoltSegment` in Weather.slang.
struct BoltSegment {
    float4 a;   // xyz: start, w: width (m)
    float4 b;   // xyz: end, w: brightness
};

/// Turns one weather intensity (0 = clear, 0.5 = rain, 1 = thunderstorm) into everything the
/// renderer and audio need, and runs the lightning simulation.
class Weather {
public:
    float intensity = 0.25f;

    /// Height lightning starts from; set by the renderer to the cloud base.
    float cloudBase = 320;
    /// Called when lightning strikes, with the position of the flash.
    std::function<void(float3)> onStrike;

    static const char* describe(float w);

    // Derived settings. Each is a piecewise-linear curve over intensity: {(intensity, value), ...}
    float cloudCoverage() const   { return curve({{0, 0}, {0.25f, 0.5f}, {0.5f, 0.72f}, {1, 0.82f}}); }
    float cloudBrightness() const { return curve({{0, 1}, {0.25f, 1}, {0.5f, 0.55f}, {1, 0.3f}}); }
    float cloudExtinction() const { return curve({{0, 1}, {0.25f, 1}, {0.5f, 1.5f}, {1, 2.2f}}); }   // denser, darker clouds
    float cloudTop() const        { return curve({{0, 620}, {0.5f, 620}, {1, 720}}); }                // storm clouds tower up
    float rain() const            { return curve({{0, 0}, {0.3f, 0}, {0.5f, 0.6f}, {1, 1}}); }
    float lightningRate() const   { return curve({{0, 0}, {0.75f, 0}, {1, 0.6f}}); }                  // strikes per second
    float sunScale() const        { return curve({{0, 1}, {0.25f, 1}, {0.5f, 0.6f}, {1, 0.35f}}); }
    float ambientScale() const    { return curve({{0, 1}, {0.25f, 1}, {0.5f, 0.85f}, {1, 0.6f}}); }
    float waveEnergy() const      { return curve({{0, 0.6f}, {0.25f, 0.7f}, {0.5f, 1.0f}, {1, 1.7f}}); }
    /// How much the sky itself turns from blue to an overcast grey (0...1).
    float overcast() const        { return curve({{0, 0}, {0.25f, 0.05f}, {0.5f, 0.85f}, {1, 1}}); }
    /// Brightness of an overcast sky, as a fraction of the sun's intensity.
    float overcastRadiance() const { return curve({{0, 0.02f}, {0.5f, 0.015f}, {1, 0.005f}}); }
    /// How much of the sun disk shows through the haze of an overcast sky.
    float sunDiskVisibility() const { return 1 - overcast(); }
    /// Light falling on rain drops (HDR, linear).
    float3 rainLight() const { return float3(0.25f, 0.27f, 0.30f) * ambientScale(); }
    /// How strongly the low haze scatters sunlight into light shafts (per meter).
    float shaftHaze() const { return curve({{0, 0.00006f}, {0.25f, 0.00008f}, {0.5f, 0.00012f}, {1, 0.00012f}}); }
    float windStrength() const { return curve({{0, 0.4f}, {0.5f, 0.8f}, {1, 1.6f}}); }
    /// Haze density at height 0 (per meter); it thins out higher up (hazeAmount in _Common.slang).
    float hazeDensity() const { return curve({{0, 0.0007f}, {0.25f, 0.0009f}, {0.5f, 0.0018f}, {1, 0.0028f}}); }
    float3 skyColor() const;

    // Lightning
    static constexpr int maxBoltSegments = 64;

    /// Current brightness of the lightning flash (0 when there is none).
    float flash() const { return flash_; }
    float3 flashPosition() const { return flashPosition_; }
    const std::vector<BoltSegment>& bolt() const { return bolt_; }
    bool boltVisible() const { return !bolt_.empty() && flash_ > 0.02f; }

    void update(double now, float dt);
    void strike(double now);

private:
    float curve(std::initializer_list<std::pair<float, float>> keys) const;

    float flash_ = 0;
    float3 flashPosition_{};
    std::vector<BoltSegment> bolt_;
    double strikeTime_ = -100;
    struct Pulse { double delay; float strength; };
    std::vector<Pulse> pulses_;
};

}  // namespace leggara
