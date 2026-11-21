#pragma once

#include <string>

#include "Math.h"

namespace leggara {

/// The clock, and where the sun and moon are at a given hour.
class TimeOfDay {
public:
    /// Hour of the day, 0...24.
    float hours = 16;
    /// When on, the clock advances by itself.
    bool animate = false;
    /// Real seconds for a full 24-hour day while animating.
    float dayLengthSeconds = 240;
    /// Moon phase, 0...1: 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
    float moonPhase = 0.5f;
    static constexpr float lunarMonthDays = 29.53f;
    /// Moonlight compared with sunlight (the real ratio is ~1:400,000; this is a game-friendly moon).
    static constexpr float moonIntensity = 0.12f;

    void update(float dt);

    static std::string describe(float hours);
    static const char* describePhase(float phase);

    float3 sunDirection() const;
    /// The moon trails the sun by phase × 24 hours: with the sun at new moon, opposite it at full.
    /// Its declination swings the other way from the sun's as it goes round.
    float3 moonDirection() const;
    /// Fraction of the moon's disk that's lit, 0 (new) ... 1 (full).
    float moonIllumination() const;
    /// Moonlight relative to a full moon. Falls faster than the lit fraction: a half moon gives
    /// only about a tenth of full moonlight, because of the shadows on its rough surface.
    float moonBrightness() const;
    /// 0 in daylight, 1 once the sun is well below the horizon.
    float nightAmount() const;
    /// How much the sky has darkened for stars to show (0 by day, 1 at full night).
    float starVisibility() const;

private:
    /// Direction towards a body at the given hour angle and declination (standard spherical astronomy).
    static float3 direction(float hours, float declination);
};

}  // namespace leggara
