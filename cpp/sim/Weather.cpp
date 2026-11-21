#include "Weather.h"

#include <random>

namespace leggara {

namespace {
// Lightning is meant to be random (the Swift app uses the system generator too), so it isn't
// seeded from anything fixed: identical snapshot runs only match while there is no storm.
std::mt19937& rng() {
    static std::mt19937 generator{std::random_device{}()};
    return generator;
}
float randomIn(float lo, float hi) { return std::uniform_real_distribution<float>(lo, hi)(rng()); }
int randomInt(int lo, int hi) { return std::uniform_int_distribution<int>(lo, hi)(rng()); }
}  // namespace

const char* Weather::describe(float w) {
    if (w < 0.1f) return "Clear";
    if (w < 0.35f) return "Fair";
    if (w < 0.65f) return "Rain";
    if (w < 0.8f) return "Heavy rain";
    return "Thunderstorm";
}

float Weather::curve(std::initializer_list<std::pair<float, float>> keys) const {
    float w = clampf(intensity, 0, 1);
    const auto* k = keys.begin();
    for (size_t i = 1; i < keys.size(); i++) {
        if (w <= k[i].first) {
            auto [x0, y0] = k[i - 1];
            auto [x1, y1] = k[i];
            return y0 + (y1 - y0) * (w - x0) / (x1 - x0);
        }
    }
    return k[keys.size() - 1].second;
}

float3 Weather::skyColor() const {
    const float3 clear{0.55f, 0.70f, 0.88f};
    const float3 grey{0.45f, 0.48f, 0.53f};
    const float3 storm{0.20f, 0.22f, 0.26f};
    float toGrey = curve({{0, 0}, {0.25f, 0}, {0.5f, 1}, {1, 1}});
    float toStorm = curve({{0, 0}, {0.5f, 0}, {1, 1}});
    float3 base = mix(mix(clear, grey, toGrey), storm, toStorm);
    return base + float3::repeating(std::min(flash_, 1.0f) * 0.3f);
}

void Weather::update(double now, float dt) {
    if (randomIn(0, 1) < lightningRate() * dt) strike(now);

    // A strike is a few quick flickers, each fading out fast.
    double t = now - strikeTime_;
    float f = 0;
    for (const Pulse& p : pulses_)
        if (t >= p.delay) f += p.strength * std::exp(-float(t - p.delay) / 0.06f);
    flash_ = std::min(f, 1.5f);
    if (t > 1) bolt_.clear();
}

namespace {
/// A jagged random walk down to the ground, with a few forks.
/// It ends below the surface; the depth buffer hides the part under the terrain.
void walk(std::vector<BoltSegment>& segments, float3 start, int steps, float drop, float width,
          float brightness, float2 drift, bool isBranch, float groundY) {
    float3 p = start;
    for (int i = 0; i < steps; i++) {
        if (int(segments.size()) >= Weather::maxBoltSegments || p.y <= groundY) return;
        float3 next = p;
        next.y = std::max(p.y - drop * randomIn(0.6f, 1.4f), groundY);
        next.x += drift.x * drop + randomIn(-9, 9);
        next.z += drift.y * drop + randomIn(-9, 9);
        segments.push_back({float4(p, width), float4(next, brightness)});
        // Fork occasionally, leaving room in the segment budget for the main channel.
        if (!isBranch && i > 2 && segments.size() < 40 && randomIn(0, 1) < 0.18f) {
            walk(segments, next, randomInt(4, 8), drop * 0.7f, width * 0.5f, brightness * 0.6f,
                 {randomIn(-0.8f, 0.8f), randomIn(-0.8f, 0.8f)}, true, groundY);
        }
        p = next;
    }
}
}  // namespace

void Weather::strike(double now) {
    strikeTime_ = now;
    pulses_ = {{0, 1}};
    int extra = randomInt(1, 3);
    for (int i = 0; i < extra; i++) pulses_.push_back({double(randomIn(0.05f, 0.35f)), randomIn(0.4f, 0.9f)});
    float3 top{randomIn(-450, 450), cloudBase + 80, randomIn(-450, 450)};
    flashPosition_ = top;

    bolt_.clear();
    constexpr float groundY = -10;
    float drop = (top.y - groundY) / 28.0f;
    walk(bolt_, top, 40, drop, 2.5f, 1, {randomIn(-0.2f, 0.2f), randomIn(-0.2f, 0.2f)}, false, groundY);
    if (onStrike) onStrike(top);
}

}  // namespace leggara
