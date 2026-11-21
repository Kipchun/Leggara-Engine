#pragma once

#include <memory>
#include <optional>

#include "../gpu/Gpu.h"
#include "../sim/Atmosphere.h"
#include "../sim/Camera.h"
#include "../sim/TimeOfDay.h"
#include "../sim/Weather.h"
#include "Uniforms.h"

namespace leggara {

/// Tunables, as in the `*Config` enums at the top of Renderer.swift (only the ones the passes
/// ported so far use).
namespace ExposureConfig {
/// Average brightness the auto-exposure aims for.
constexpr float key = 0.16f;
/// How far exposure follows the scene (1 = fully, 0 = fixed). Below 1, so storms still look dark.
constexpr float compensation = 0.7f;
/// How quickly exposure adapts, per second.
constexpr float adaptationRate = 1.5f;
}  // namespace ExposureConfig

namespace GradingConfig {
/// How much of the blurred bloom image is blended in (energy-conserving mix).
constexpr float bloomStrength = 0.06f;
constexpr int bloomLevels = 5;
constexpr float vignette = 0.22f;
constexpr float contrast = 1.06f;
constexpr float saturation = 1.08f;
/// Gentle split toning: slightly cool shadows, slightly warm highlights.
constexpr float3 shadowTint{0.96f, 1.0f, 1.05f};
constexpr float3 highlightTint{1.04f, 1.0f, 0.95f};
}  // namespace GradingConfig

namespace TAAConfig {
/// Strength of the sharpening applied when tone mapping (it offsets the softness TAA adds; the
/// tone mapping pass applies it already, so the image is sharpened the same way as the Swift app's).
constexpr float sharpening = 0.25f;
}  // namespace TAAConfig

namespace CloudConfig {
constexpr float baseHeight = 320;
}  // namespace CloudConfig

/// Owns everything GPU-side; `encodeFrame` is the per-frame pass list. Phase 2 has the sky and
/// the post chain's ends (auto-exposure, tone mapping); the other passes of Renderer.swift
/// come in phase 3, in the order CLAUDE.md lists them.
class Renderer {
public:
    /// Compiles the shaders and builds the one-time tables. Throws std::runtime_error
    /// ("Pipeline creation failed: …") if a shader doesn't compile.
    Renderer(gpu::Device& device, gpu::PixelFormat outputFormat);
    ~Renderer();

    OrbitCamera camera;
    TimeOfDay timeOfDay;
    Weather weather;

    /// Bloom and color grading on/off (for comparing).
    bool postEffects = true;
    /// Snapshots jump straight to the right exposure instead of adapting over a second or two.
    bool adaptExposureInstantly = false;
    /// Snapshot mode with `LEGGARA_FIXED_CLOCK=1`: frames run on a clock that starts 100 s after
    /// startup and advances by exactly 1/60 s per frame, so identical runs give identical images.
    void startFixedClock() { fixedClock_ = lastTime_ = 100; }
    void advanceFixedClock() { if (fixedClock_) *fixedClock_ += 1.0 / 60.0; }

    /// Encodes a full frame into `output` (the window's drawable or a snapshot texture).
    void encodeFrame(gpu::CommandBuffer& commandBuffer, gpu::Texture& output);

    float exposure() const { return exposure_; }
    /// Last measured average scene luminance (what auto-exposure aims from).
    float averageLuminance() const;
    /// Seconds since the renderer started (the clock the frames run on).
    double now() const;

private:
    void updateLights();
    void updateExposure(float dt);
    Grading currentGrading() const;
    gpu::Texture& ensureTarget(std::unique_ptr<gpu::Texture>& texture, uint32_t width, uint32_t height,
                               gpu::PixelFormat format, uint32_t usage, const char* label);

    gpu::Device& device_;
    double lastTime_ = 0;
    std::optional<double> fixedClock_;

    // Sky and HDR
    /// Everything is rendered and lit in linear HDR and only tone mapped at the end. RG11B10 is a
    /// packed 32-bit float format: HDR range at half the memory traffic of 16-bit RGBA (no alpha needed).
    static constexpr gpu::PixelFormat hdrFormat = gpu::PixelFormat::RG11B10Float;
    static constexpr gpu::PixelFormat depthFormat = gpu::PixelFormat::Depth32Float;
    std::unique_ptr<gpu::Library> skyLibrary_, postLibrary_;
    std::unique_ptr<gpu::RenderPipeline> skyPipeline_, tonemapPipeline_;
    std::unique_ptr<gpu::ComputePipeline> skyViewPipeline_, luminancePipeline_;
    std::unique_ptr<gpu::Texture> transmittanceLUT_, skyViewLUT_;
    std::unique_ptr<gpu::Texture> hdrTarget_, depthTarget_;
    /// Stand-in for the bloom chain until it's ported: a single black texel.
    std::unique_ptr<gpu::Texture> blackBloom_;
    std::unique_ptr<gpu::Buffer> luminanceBuffer_;
    float exposure_ = 1;

    /// The sun and moon this frame (LEGGARA_SUN pins the sun).
    float3 sunDirection_{0, 1, 0};
    float3 moonDirection_{0, -1, 0};
    /// The main light this frame: the sun by day, the moon by night (direction towards it, and its color).
    /// Not used by the sky; terrain and the rest of the scene light with it in phase 3.
    float3 lightDirection_ = normalize(float3(0.75f, 0.5f, 0.43f));
    float3 lightColor_{};
};

}  // namespace leggara
