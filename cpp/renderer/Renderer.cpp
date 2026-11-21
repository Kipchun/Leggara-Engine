#include "Renderer.h"

#include <chrono>
#include <cstdlib>
#include <stdexcept>
#include <string>

namespace leggara {

namespace {

/// `LEGGARA_SUN=x,y,z` pins the light direction (debugging); otherwise the time of day drives it.
std::optional<float3> sunOverride() {
    const char* v = std::getenv("LEGGARA_SUN");
    if (!v) return std::nullopt;
    float x, y, z;
    if (std::sscanf(v, "%f,%f,%f", &x, &y, &z) != 3) return std::nullopt;
    return normalize({x, y, z});
}

/// `LEGGARA_EXPOSURE=1` fixes the exposure (debugging aid: bypasses auto-exposure).
std::optional<float> exposureOverride() {
    const char* v = std::getenv("LEGGARA_EXPOSURE");
    if (!v) return std::nullopt;
    char* end = nullptr;
    float value = std::strtof(v, &end);
    if (end == v) return std::nullopt;
    return value;
}

double monotonicSeconds() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

const double startSeconds = monotonicSeconds();

}  // namespace

Renderer::Renderer(gpu::Device& device, gpu::PixelFormat outputFormat) : device_(device) {
    weather.cloudBase = CloudConfig::baseHeight;
    lastTime_ = now();

    try {
        // Shaders are compiled from source at runtime (no offline Metal toolchain needed).
        skyLibrary_ = device.loadLibrary("Sky");
        postLibrary_ = device.loadLibrary("Post");

        gpu::RenderPipelineDesc sky;
        sky.library = skyLibrary_.get();
        sky.vertex = "sky_vertex";
        sky.fragment = "sky_fragment";
        sky.colors[0] = hdrFormat;
        // The scene pass has a depth buffer (terrain and the rest draw after the sky); the sky
        // neither tests nor writes it.
        sky.depth = depthFormat;
        sky.depthCompare = gpu::CompareFunction::Always;
        sky.depthWrite = false;
        sky.label = "sky";
        skyPipeline_ = device.renderPipeline(sky);

        // Final pass: HDR -> exposure -> ACES -> sRGB on screen.
        gpu::RenderPipelineDesc tonemap;
        tonemap.library = postLibrary_.get();
        tonemap.vertex = "post_vertex";
        tonemap.fragment = "tonemap_fragment";
        tonemap.colors[0] = outputFormat;
        tonemap.label = "tonemap";
        tonemapPipeline_ = device.renderPipeline(tonemap);

        skyViewPipeline_ = device.computePipeline(*skyLibrary_, "sky_view_lut");
        luminancePipeline_ = device.computePipeline(*postLibrary_, "average_luminance");

        // How much sunlight survives through the atmosphere, for every height and angle. Built once.
        auto transmittancePipeline = device.computePipeline(*skyLibrary_, "transmittance_lut");
        transmittanceLUT_ = device.texture({256, 64, gpu::PixelFormat::RGBA16Float, gpu::Sampled | gpu::Storage,
                                            gpu::Memory::Private, "transmittance"});
        gpu::FrameScope scope;
        auto cmd = device.commandBuffer();
        {
            auto enc = cmd->computeEncoder();
            enc->setPipeline(*transmittancePipeline);
            enc->setTexture(0, transmittanceLUT_.get());
            enc->dispatchThreads(256, 64, 1, 16, 16, 1);
            enc->end();
        }
        cmd->commit();
        cmd->waitUntilCompleted();
    } catch (const std::exception& e) {
        throw std::runtime_error(std::string("Pipeline creation failed: ") + e.what());
    }

    // Sky radiance in every direction from the camera, rebuilt every frame.
    skyViewLUT_ = device.texture({200, 100, gpu::PixelFormat::RGBA16Float, gpu::Sampled | gpu::Storage,
                                  gpu::Memory::Private, "sky view"});

    blackBloom_ = device.texture({1, 1, gpu::PixelFormat::RGBA16Float, gpu::Sampled, gpu::Memory::Shared, "no bloom"});
    const uint16_t black[4] = {0, 0, 0, 0x3c00};   // half floats: 0, 0, 0, 1
    blackBloom_->write(black, sizeof black);

    float4 initialLuminance{ExposureConfig::key, 0, 0, 0};
    luminanceBuffer_ = device.buffer(sizeof initialLuminance, gpu::Memory::Shared, &initialLuminance);
}

Renderer::~Renderer() = default;

double Renderer::now() const { return monotonicSeconds() - startSeconds; }

float Renderer::averageLuminance() const {
    return *static_cast<const float*>(luminanceBuffer_->contents());
}

gpu::Texture& Renderer::ensureTarget(std::unique_ptr<gpu::Texture>& texture, uint32_t width, uint32_t height,
                                     gpu::PixelFormat format, uint32_t usage, const char* label) {
    if (!texture || texture->width() != width || texture->height() != height)
        texture = device_.texture({width, height, format, usage, gpu::Memory::Private, label});
    return *texture;
}

/// Picks this frame's main light. The sun until it sets; then the moon. The switch happens when
/// the sun's light at the ground has already faded to nothing, so it can't be seen.
void Renderer::updateLights() {
    static const std::optional<float3> fixedSun = sunOverride();
    if (fixedSun) {
        sunDirection_ = *fixedSun;
        moonDirection_ = -*fixedSun;
    } else {
        sunDirection_ = timeOfDay.sunDirection();
        moonDirection_ = timeOfDay.moonDirection();
    }
    float3 sun = Atmosphere::sunColor(sunDirection_);
    float3 moon = Atmosphere::transmittance(moonDirection_) * TimeOfDay::moonIntensity * timeOfDay.moonBrightness()
                * float3(0.82f, 0.9f, 1.0f);
    if (reduceAdd(sun) > 0 || reduceAdd(moon) <= 0) {
        lightDirection_ = sunDirection_.y > 0 ? sunDirection_ : float3(sunDirection_.x, 0.01f, sunDirection_.z);
        lightColor_ = sun;
    } else {
        lightDirection_ = moonDirection_;
        lightColor_ = moon;
    }
}

/// Moves exposure towards what last frame's average brightness calls for.
void Renderer::updateExposure(float dt) {
    static const std::optional<float> fixed = exposureOverride();
    if (fixed) {
        exposure_ = *fixed;
        return;
    }
    float average = std::max(averageLuminance(), 1e-4f);
    float full = std::log(ExposureConfig::key / average);
    float target = std::exp(clampf(full * ExposureConfig::compensation, std::log(0.05f), std::log(50.0f)));
    if (adaptExposureInstantly) {
        exposure_ = target;
    } else {
        float rate = 1 - std::exp(-dt * ExposureConfig::adaptationRate);
        exposure_ = std::exp(std::log(exposure_) + (std::log(target) - std::log(exposure_)) * rate);
    }
}

/// The grade for this moment: warmer around sunrise and sunset, flatter, cooler and less
/// saturated in storms, slightly cooler at night. Neutral when post effects are off.
Grading Renderer::currentGrading() const {
    // Until bloom is ported, there are no bloom levels (the tone mapping divides by at least 1).
    const float bloomLevels = 0;
    if (!postEffects) {
        return {{1, 1, 1, 0}, {1, 1, 0, 0}, {1, 1, 1, 0}, {1, 1, 1, bloomLevels}};
    }
    float elevation = sunDirection_.y;
    float golden = clampf((0.3f - elevation) / 0.25f, 0, 1) * clampf((elevation + 0.08f) / 0.08f, 0, 1);
    float storm = weather.overcast();
    float night = timeOfDay.nightAmount();
    float warmth = 0.10f * golden - 0.05f * night - 0.05f * storm;
    float toneDown = 1 - 0.5f * storm;
    return {
        {1 + warmth, 1, 1 - warmth * 1.2f, 0},
        {GradingConfig::contrast - 0.10f * storm, GradingConfig::saturation - 0.25f * storm + 0.05f * golden,
         GradingConfig::vignette, GradingConfig::bloomStrength},
        float4(mix(float3::repeating(1), GradingConfig::shadowTint, toneDown), 0),
        float4(mix(float3::repeating(1), GradingConfig::highlightTint, toneDown), bloomLevels),
    };
}

/// Encodes a full frame into `output`. So far:
/// 0. sky view table (compute), 1. sky into the HDR target, 2. average brightness for
/// auto-exposure, 3. tone mapping to `output`.
/// Not yet: TAA, so the scene renders at the output resolution with no jitter (the Swift app
/// renders at 75% and lets TAA upscale).
void Renderer::encodeFrame(gpu::CommandBuffer& commandBuffer, gpu::Texture& output) {
    double nowSeconds = fixedClock_ ? *fixedClock_ : now();
    float dt = std::min(float(nowSeconds - lastTime_), 0.1f);
    lastTime_ = nowSeconds;
    float time = float(nowSeconds);
    weather.update(nowSeconds, dt);
    updateExposure(dt);
    timeOfDay.update(dt);
    updateLights();

    uint32_t width = output.width(), height = output.height();
    float4x4 projection = float4x4::perspective(kPi / 3, float(width) / float(std::max(height, 1u)), 0.5f, 6000);
    float4x4 viewProjection = projection * camera.viewMatrix();
    float3 cameraPosition = camera.position();

    float flash = weather.flash();
    float daylight = clampf((sunDirection_.y + 0.1f) / 0.2f, 0, 1);   // how much the overcast glows: from the sun or the moon
    SkyUniforms sky{
        viewProjection.inverse(),
        float4(cameraPosition, 1),
        float4(sunDirection_, weather.sunDiskVisibility()),
        float4(Atmosphere::sunColor(sunDirection_), 0),
        {weather.overcast(),
         weather.overcastRadiance() * (Atmosphere::sunIntensity * daylight
                                       + TimeOfDay::moonIntensity * std::max(timeOfDay.moonBrightness(), 0.05f) * (1 - daylight)),
         flash, Atmosphere::sunIntensity},
        float4(moonDirection_, TimeOfDay::moonIntensity * timeOfDay.moonBrightness()),
        {timeOfDay.starVisibility() * (1 - weather.overcast()), timeOfDay.hours / 24 * 2 * kPi,
         weather.sunDiskVisibility(), time},
        {timeOfDay.moonIllumination(), 0, 0, 0},
    };

    // 0. Sky view table (sky radiance in every direction)
    {
        auto enc = commandBuffer.computeEncoder();
        enc->setPipeline(*skyViewPipeline_);
        enc->setTexture(0, skyViewLUT_.get());
        enc->setTexture(1, transmittanceLUT_.get());
        enc->setBytes(0, sky);
        enc->dispatchThreads(skyViewLUT_->width(), skyViewLUT_->height(), 1, 16, 16, 1);
        enc->end();
    }

    // 1. Sky into the HDR target (terrain and the rest of the scene go here in phase 3)
    gpu::Texture& hdr = ensureTarget(hdrTarget_, width, height, hdrFormat, gpu::Sampled | gpu::RenderTarget, "hdr");
    gpu::Texture& depth = ensureTarget(depthTarget_, width, height, depthFormat, gpu::RenderTarget, "depth");
    {
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &hdr;
        pass.colors[0].load = gpu::LoadAction::DontCare;   // the sky covers every pixel
        pass.colors[0].store = gpu::StoreAction::Store;
        pass.depth.texture = &depth;
        pass.depth.load = gpu::LoadAction::Clear;
        pass.depth.clear = 1;
        pass.depth.store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*skyPipeline_);
        enc->setBytes(gpu::Stage::Fragment, 0, sky);
        enc->setTexture(gpu::Stage::Fragment, 0, skyViewLUT_.get());
        enc->draw(3);
        enc->end();
    }

    // 2. Average brightness for next frame's exposure
    {
        auto enc = commandBuffer.computeEncoder();
        enc->setPipeline(*luminancePipeline_);
        enc->setTexture(0, &hdr);
        enc->setBuffer(0, luminanceBuffer_.get());
        enc->dispatchGroups(1, 1, 1, 16, 16, 1);
        enc->end();
    }

    // 3. Tone map to the output (with light sharpening and color grading). Bloom isn't ported
    // yet: a black texture stands in, so with post effects on the image is `bloomStrength`
    // (6%) darker than the Swift app's.
    Grading grading = currentGrading();
    TonemapParams post{exposure_, TAAConfig::sharpening, timeOfDay.nightAmount(), 0};
    {
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &output;
        pass.colors[0].load = gpu::LoadAction::DontCare;
        pass.colors[0].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*tonemapPipeline_);
        enc->setTexture(gpu::Stage::Fragment, 0, &hdr);
        enc->setTexture(gpu::Stage::Fragment, 1, blackBloom_.get());
        enc->setBytes(gpu::Stage::Fragment, 1, grading);
        enc->setBytes(gpu::Stage::Fragment, 0, post);
        enc->draw(3);
        enc->end();
    }
}

}  // namespace leggara
