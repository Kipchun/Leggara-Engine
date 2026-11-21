#include "TimeOfDay.h"

#include <cstdio>

namespace leggara {

namespace {
// Summer at mid-northern latitude: noon sun about 60° up, sunrise ~5:00, sunset ~19:00.
constexpr float latitude = 45 * kPi / 180;
constexpr float declination = 15 * kPi / 180;
/// Turns the compass so 4 pm matches the engine's earlier fixed afternoon sun.
constexpr float azimuthOffset = 3.4749f;
}  // namespace

void TimeOfDay::update(float dt) {
    if (!animate) return;
    float days = dt / dayLengthSeconds;
    hours = std::fmod(hours + days * 24, 24.0f);
    moonPhase = std::fmod(moonPhase + days / lunarMonthDays, 1.0f);
}

std::string TimeOfDay::describe(float hours) {
    int h = int(hours) % 24, m = int((hours - float(int(hours))) * 60);
    char text[8];
    std::snprintf(text, sizeof text, "%02d:%02d", h, m);
    return text;
}

const char* TimeOfDay::describePhase(float p) {
    if (p < 0.03f || p >= 0.97f) return "New moon";
    if (p < 0.22f) return "Waxing crescent";
    if (p < 0.28f) return "First quarter";
    if (p < 0.47f) return "Waxing gibbous";
    if (p < 0.53f) return "Full moon";
    if (p < 0.72f) return "Waning gibbous";
    if (p < 0.78f) return "Last quarter";
    return "Waning crescent";
}

float3 TimeOfDay::direction(float hours, float dec) {
    float H = (hours - 12) / 24 * 2 * kPi;   // 0 at noon, positive in the afternoon (sun in the west)
    float east = -std::cos(dec) * std::sin(H);
    float up = std::sin(latitude) * std::sin(dec) + std::cos(latitude) * std::cos(dec) * std::cos(H);
    float north = std::cos(latitude) * std::sin(dec) - std::sin(latitude) * std::cos(dec) * std::cos(H);
    float c = std::cos(azimuthOffset), s = std::sin(azimuthOffset);
    return normalize({c * east - s * north, up, s * east + c * north});
}

float3 TimeOfDay::sunDirection() const { return direction(hours, declination); }

float3 TimeOfDay::moonDirection() const {
    return direction(hours - moonPhase * 24, declination * 0.9f * std::cos(moonPhase * 2 * kPi));
}

float TimeOfDay::moonIllumination() const { return (1 - std::cos(moonPhase * 2 * kPi)) / 2; }

float TimeOfDay::moonBrightness() const { return std::pow(moonIllumination(), 3.0f); }

float TimeOfDay::nightAmount() const {
    float y = sunDirection().y;
    return clampf((0.02f - y) / 0.14f, 0, 1);
}

float TimeOfDay::starVisibility() const {
    float y = sunDirection().y;
    return clampf((-0.05f - y) / 0.15f, 0, 1);
}

}  // namespace leggara
