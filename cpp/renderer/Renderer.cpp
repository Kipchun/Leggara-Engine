#include "Renderer.h"

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <string>

#include "../assets/TerrainTextures.h"

namespace leggara {

float CloudConfig::shadowHalfExtent(float3 L) {
    // Capped: with the sun near the horizon the drift gets huge, and those long, faint
    // shadows don't need full coverage.
    float drift = std::min(750 * std::sqrt(L.x * L.x + L.z * L.z) / std::max(L.y, 0.1f), 2500.0f);
    return TerrainConfig::sizeMeters / 2 + drift + 50;
}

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

/// Halton low-discrepancy sequence: spreads the sub-pixel jitter evenly over the pixel.
float halton(int index, int base) {
    float f = 1, r = 0;
    int i = index;
    while (i > 0) {
        f /= float(base);
        r += f * float(i % base);
        i /= base;
    }
    return r;
}

/// Runs one-time GPU work and waits for it.
template <typename Record>
void runOnce(gpu::Device& device, Record record) {
    gpu::FrameScope scope;
    auto cmd = device.commandBuffer();
    record(*cmd);
    cmd->commit();
    cmd->waitUntilCompleted();
}

}  // namespace

Renderer::Renderer(gpu::Device& device, gpu::PixelFormat outputFormat) : device_(device) {
    weather.cloudBase = CloudConfig::baseHeight;
    lastTime_ = now();
    static const std::optional<float3> fixedSun = sunOverride();

    try {
        // Shaders are compiled from source at runtime (no offline Metal toolchain needed).
        terrainLibrary_ = device.loadLibrary("Terrain");
        cloudLibrary_ = device.loadLibrary("Clouds");
        weatherLibrary_ = device.loadLibrary("Weather");
        waterLibrary_ = device.loadLibrary("Water");
        skyLibrary_ = device.loadLibrary("Sky");
        postLibrary_ = device.loadLibrary("Post");

        // A render pipeline with one color target (or none), optional depth and blending.
        struct Depth { gpu::CompareFunction compare = gpu::CompareFunction::Always; bool write = false; };
        auto pipeline = [&](const gpu::Library& library, const char* vertex, const char* fragment,
                            gpu::PixelFormat color, gpu::PixelFormat depth = gpu::PixelFormat::Invalid,
                            Depth depthState = {}, gpu::BlendDesc blend = {}) {
            gpu::RenderPipelineDesc d;
            d.library = &library;
            d.vertex = vertex;
            d.fragment = fragment ? fragment : "";
            d.colors[0] = color;
            d.blend[0] = blend;
            d.depth = depth;
            d.depthCompare = depthState.compare;
            d.depthWrite = depthState.write;
            d.label = fragment ? fragment : vertex;
            return device.renderPipeline(d);
        };
        const gpu::PixelFormat hdr = hdrFormat;
        const Depth depthWrite{gpu::CompareFunction::Less, true};    // opaque geometry
        const Depth depthTest{gpu::CompareFunction::Less, false};    // lightning: hidden by hills, writes nothing
        const Depth noDepth{};                                       // sky, composite: always drawn
        auto additive = gpu::BlendDesc{true, gpu::BlendFactor::One, gpu::BlendFactor::One};

        terrainPipeline_ = pipeline(*terrainLibrary_, "terrain_vertex", "terrain_fragment", hdr, depthFormat, depthWrite);
        skyPipeline_ = pipeline(*skyLibrary_, "sky_vertex", "sky_fragment", hdr, depthFormat, noDepth);
        // Final pass: HDR -> exposure -> ACES -> sRGB on screen.
        tonemapPipeline_ = pipeline(*postLibrary_, "post_vertex", "tonemap_fragment", outputFormat);
        bloomDownPipeline_ = pipeline(*postLibrary_, "post_vertex", "bloom_downsample", hdr);
        bloomUpPipeline_ = pipeline(*postLibrary_, "post_vertex", "bloom_upsample", hdr, gpu::PixelFormat::Invalid,
                                    noDepth, additive);   // add onto the larger level
        // TAA writes two targets at once: the new history and the image to display.
        {
            gpu::RenderPipelineDesc d;
            d.library = postLibrary_.get();
            d.vertex = "post_vertex";
            d.fragment = "taa_fragment";
            d.colors[0] = hdr;
            d.colors[1] = hdr;
            d.label = "taa";
            taaPipeline_ = device.renderPipeline(d);
        }
        // Water: full-screen pass that copies the scene and shades water where it's in front.
        waterPipeline_ = pipeline(*waterLibrary_, "water_fullscreen_vertex", "water_fragment", hdr);
        vegetationLibrary_ = device.loadLibrary("Vegetation");
        grassMeshes_ = MeshAssets::loadGrass(device);
        if (grassMeshes_) {
            grassPipeline_ = pipeline(*vegetationLibrary_, "grass_mesh_vertex", "grass_mesh_fragment", hdr, depthFormat, depthWrite);
        } else {
            grassPipeline_ = pipeline(*vegetationLibrary_, "grass_vertex", "grass_fragment", hdr, depthFormat, depthWrite);
        }
        treeMeshes_ = MeshAssets::loadTrees(device);
        if (treeMeshes_) {
            treePipeline_ = pipeline(*vegetationLibrary_, "tree_mesh_vertex", "tree_mesh_fragment", hdr, depthFormat, depthWrite);
        } else {
            treePipeline_ = pipeline(*vegetationLibrary_, "tree_vertex", "tree_fragment", hdr, depthFormat, depthWrite);
        }
        // Depth-only versions for the shadow map (same vertex shaders, the sun's view instead of
        // the camera's). Mesh models need a fragment stage in the shadow pass too, for the leaf
        // and blade cut-outs.
        const gpu::PixelFormat none = gpu::PixelFormat::Invalid;
        treeShadowPipeline_ = treeMeshes_
            ? pipeline(*vegetationLibrary_, "tree_mesh_vertex", "tree_mesh_shadow_fragment", none, depthFormat, depthWrite)
            : pipeline(*vegetationLibrary_, "tree_vertex", nullptr, none, depthFormat, depthWrite);
        grassShadowPipeline_ = grassMeshes_
            ? pipeline(*vegetationLibrary_, "grass_mesh_vertex", "grass_mesh_shadow_fragment", none, depthFormat, depthWrite)
            : pipeline(*vegetationLibrary_, "grass_vertex", nullptr, none, depthFormat, depthWrite);
        // Ray-march pass: writes (light, transmittance) into a half-res float target.
        cloudPipeline_ = pipeline(*cloudLibrary_, "fullscreen_vertex", "clouds_fragment", gpu::PixelFormat::RGBA16Float);
        // Composite: scene * transmittance + cloud light.
        compositePipeline_ = pipeline(*cloudLibrary_, "fullscreen_vertex", "composite_fragment", hdr, depthFormat, noDepth,
                                      {true, gpu::BlendFactor::One, gpu::BlendFactor::SourceAlpha});
        // Lightning adds light on top of the scene.
        boltPipeline_ = pipeline(*weatherLibrary_, "bolt_vertex", "bolt_fragment", hdr, depthFormat, depthTest, additive);
        // Rain drops are premultiplied-alpha streaks.
        // Drawn at full resolution after TAA, without depth (drops only exist close to the camera).
        rainPipeline_ = pipeline(*weatherLibrary_, "rain_vertex", "rain_fragment", hdr, none, noDepth,
                                 {true, gpu::BlendFactor::One, gpu::BlendFactor::OneMinusSourceAlpha});

        generateHeightMap(*device.computePipeline(*terrainLibrary_, "generate_heightmap"));
        generateCloudNoise(*device.computePipeline(*cloudLibrary_, "generate_cloud_noise"));
        terrainLightingPipeline_ = device.computePipeline(*terrainLibrary_, "terrain_lighting");
        float3 initialLight = fixedSun ? *fixedSun : timeOfDay.sunDirection();
        terrainLightingTextures_[0] = generateTerrainLighting(initialLight);
        terrainLightingTextures_[1] = generateTerrainLighting(initialLight);
        bakedLightDirection_ = initialLight;

        grassGeneratePipeline_ = device.computePipeline(*vegetationLibrary_,
                                                        grassMeshes_ ? "grass_mesh_generate" : "grass_generate");
        // Per type: index count, instance count, first index, base vertex, base instance (an
        // indexed draw). The procedural tree uses the first four words as a plain draw instead
        // (vertex count, instance count, first vertex, base instance), so its slots stay zero.
        std::vector<uint32_t> treeArgsInit = treeMeshes_ ? treeMeshes_->drawArguments()
                                                         : std::vector<uint32_t>{uint32_t(VegetationConfig::treeVertices), 0, 0, 0, 0};
        treeTypes_ = int(treeArgsInit.size() / 5);
        treeCapacity_ = VegetationConfig::maxTrees / treeTypes_;
        if (grassMeshes_) {
            std::vector<uint32_t> clumpArgs = grassMeshes_->drawArguments();
            grassBlades_.push_back(device.buffer(grassMeshes_->parts.size() * VegetationConfig::grassClumpCapacity * 32,
                                                 gpu::Memory::Private));
            grassArgs_.push_back(device.buffer(clumpArgs.size() * 4, gpu::Memory::Shared, clumpArgs.data()));
        } else {
            for (size_t i = 0; i < VegetationConfig::grassLayers.size(); i++) {
                uint32_t grassArgsInit[4] = {uint32_t(VegetationConfig::bladeVertices), 0, 0, 0};
                grassBlades_.push_back(device.buffer(size_t(VegetationConfig::maxBlades) * 32, gpu::Memory::Private));
                grassArgs_.push_back(device.buffer(16, gpu::Memory::Shared, grassArgsInit));
            }
        }
        trees_ = device.buffer(size_t(VegetationConfig::maxTrees) * 32, gpu::Memory::Private);
        treeArgs_ = device.buffer(treeArgsInit.size() * 4, gpu::Memory::Shared, treeArgsInit.data());
        std::vector<uint32_t> viewArgs;
        for (int v = 0; v < treeViews; v++) viewArgs.insert(viewArgs.end(), treeArgsInit.begin(), treeArgsInit.end());
        culledTrees_ = device.buffer(size_t(treeViews) * VegetationConfig::maxTrees * 32, gpu::Memory::Private);
        culledTreeArgs_ = device.buffer(viewArgs.size() * 4, gpu::Memory::Private);
        treeArgsZero_ = device.buffer(viewArgs.size() * 4, gpu::Memory::Shared, viewArgs.data());
        treeCullPipeline_ = device.computePipeline(*vegetationLibrary_, "trees_cull");
        placeTrees(*device.computePipeline(*vegetationLibrary_, "trees_generate"), treeTypes_);

        materialLibrary_ = device.loadLibrary("Materials");
        generateMaterials(*device.computePipeline(*materialLibrary_, "generate_material"));
        generateShoreDistance(*waterLibrary_);
        cloudShadowPipeline_ = device.computePipeline(*cloudLibrary_, "cloud_shadow_map");
        skyViewPipeline_ = device.computePipeline(*skyLibrary_, "sky_view_lut");
        luminancePipeline_ = device.computePipeline(*postLibrary_, "average_luminance");
        generateTransmittanceLUT(*device.computePipeline(*skyLibrary_, "transmittance_lut"));
    } catch (const std::exception& e) {
        throw std::runtime_error(std::string("Pipeline creation failed: ") + e.what());
    }

    cloudShadowMap_ = device.texture({CloudConfig::shadowMapSize, CloudConfig::shadowMapSize, gpu::PixelFormat::R16Float,
                                      gpu::Sampled | gpu::Storage, gpu::Memory::Private, "cloud shadow map"});
    shadowMap_ = device.texture({ShadowConfig::resolution, ShadowConfig::resolution, gpu::PixelFormat::Depth32Float,
                                 gpu::RenderTarget | gpu::Sampled, gpu::Memory::Private, "shadow cascades",
                                 gpu::TextureType::Tex2DArray, uint32_t(ShadowConfig::splits.size())});
    // Sky radiance in every direction from the camera, rebuilt every frame.
    skyViewLUT_ = device.texture({200, 100, gpu::PixelFormat::RGBA16Float, gpu::Sampled | gpu::Storage,
                                  gpu::Memory::Private, "sky view"});
    float4 initialLuminance{ExposureConfig::key, 0, 0, 0};
    luminanceBuffer_ = device.buffer(sizeof initialLuminance, gpu::Memory::Shared, &initialLuminance);
    makeTerrainIndices();
}

Renderer::~Renderer() = default;

double Renderer::now() const { return monotonicSeconds() - startSeconds; }

float Renderer::averageLuminance() const { return *static_cast<const float*>(luminanceBuffer_->contents()); }

// ---------------------------------------------------------------------------
// One-time setup
// ---------------------------------------------------------------------------

/// Fills a (vertices per side)² float texture with terrain heights on the GPU.
void Renderer::generateHeightMap(gpu::ComputePipeline& pipeline) {
    const uint32_t side = TerrainConfig::verticesPerSide;
    heightMap_ = device_.texture({side, side, gpu::PixelFormat::R32Float, gpu::Sampled | gpu::Storage,
                                  gpu::Memory::Private, "heightmap"});
    float2 layout{TerrainConfig::metersPerCell, TerrainConfig::sizeMeters / 2};
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(pipeline);
        enc->setTexture(0, heightMap_.get());
        enc->setBytes(0, layout);
        enc->dispatchThreads(side, side, 1, 16, 16, 1);
        enc->end();
    });
}

/// Signed distance (m) from every heightmap point to the nearest shoreline, positive in water (r),
/// and the fetch: largest such distance within ~40 m (g).
/// Built with jump flooding: seed the shoreline, then spread the nearest seed in passes of
/// halving step size (512, 256, ... 1).
void Renderer::generateShoreDistance(gpu::Library& water) {
    auto initPipeline = device_.computePipeline(water, "shore_init");
    auto jfaPipeline = device_.computePipeline(water, "shore_jfa");
    auto finishPipeline = device_.computePipeline(water, "shore_finish");
    auto fetchPipeline = device_.computePipeline(water, "shore_fetch");
    const uint32_t n = heightMap_->width();
    const uint32_t usage = gpu::Sampled | gpu::Storage;
    auto a = device_.texture({n, n, gpu::PixelFormat::RG32Float, usage, gpu::Memory::Private, "shore seeds A"});
    auto b = device_.texture({n, n, gpu::PixelFormat::RG32Float, usage, gpu::Memory::Private, "shore seeds B"});
    auto dist = device_.texture({n, n, gpu::PixelFormat::R16Float, usage, gpu::Memory::Private, "shore distance"});
    shoreDistance_ = device_.texture({n, n, gpu::PixelFormat::RG16Float, usage, gpu::Memory::Private, "shore"});

    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        float waterLevel = TerrainConfig::waterLevel;
        enc->setPipeline(*initPipeline);
        enc->setTexture(0, heightMap_.get());
        enc->setTexture(1, a.get());
        enc->setBytes(0, waterLevel);
        enc->dispatchThreads(n, n, 1, 16, 16, 1);

        int step = 1;
        while (step * 2 < int(n)) step *= 2;
        enc->setPipeline(*jfaPipeline);
        gpu::Texture* from = a.get();
        gpu::Texture* to = b.get();
        while (step >= 1) {
            int32_t s = step;
            enc->setTexture(0, from);
            enc->setTexture(1, to);
            enc->setBytes(0, s);
            enc->dispatchThreads(n, n, 1, 16, 16, 1);
            std::swap(from, to);
            step /= 2;
        }

        float2 params{TerrainConfig::waterLevel, TerrainConfig::metersPerCell};
        enc->setPipeline(*finishPipeline);
        enc->setTexture(0, from);
        enc->setTexture(1, heightMap_.get());
        enc->setTexture(2, dist.get());
        enc->setBytes(0, params);
        enc->dispatchThreads(n, n, 1, 16, 16, 1);

        // Second channel: fetch (how much open water is nearby), so ponds stay calm.
        float metersPerTexel = TerrainConfig::metersPerCell;
        enc->setPipeline(*fetchPipeline);
        enc->setTexture(0, dist.get());
        enc->setTexture(1, shoreDistance_.get());
        enc->setBytes(0, metersPerTexel);
        enc->dispatchThreads(n, n, 1, 16, 16, 1);
        enc->end();
    });
}

/// Scatters the trees once (they don't move): one candidate per 4.5 m cell, kept where forests grow.
void Renderer::placeTrees(gpu::ComputePipeline& pipeline, int types) {
    VegetationUniforms u{float4x4::identity(), {}, {0, 1, 0, TerrainConfig::waterLevel}, {},
                         {TerrainConfig::sizeMeters / 2, TerrainConfig::metersPerCell, 0, 0}, {}};
    uint32_t maxTrees = uint32_t(VegetationConfig::maxTrees / types);   // per type
    uint32_t typeCount = uint32_t(types);
    uint32_t n = uint32_t(TerrainConfig::sizeMeters / 4.5f);
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(pipeline);
        enc->setBytes(0, u);
        enc->setBuffer(1, trees_.get());
        enc->setBuffer(2, treeArgs_.get());
        enc->setBytes(3, maxTrees);
        enc->setBytes(4, typeCount);
        enc->setTexture(0, heightMap_.get());
        enc->setTexture(1, cloudNoise_.get());
        enc->dispatchThreads(n, n, 1, 16, 16, 1);
        enc->end();
    });
    // Clamp in case more trees qualified than the buffer holds.
    auto* args = static_cast<uint32_t*>(treeArgs_->contents());
    uint32_t total = 0;
    std::string parts;
    for (int t = 0; t < types; t++) {
        uint32_t& count = args[t * 5 + 1];
        count = std::min(count, maxTrees);
        total += count;
        parts += (t ? " + " : "") + std::to_string(count);
    }
    std::printf("Trees placed: %u%s\n", total, types > 1 ? (" (" + parts + ")").c_str() : "");
}

/// Builds the six terrain materials (1024², with mipmaps for distant ground): procedural first,
/// then the photographed texture sets overwrite the layers they cover.
void Renderer::generateMaterials(gpu::ComputePipeline& pipeline) {
    const uint32_t size = 1024, layers = 6;
    gpu::TextureDesc desc{size, size, gpu::PixelFormat::RGBA8Unorm, gpu::Sampled | gpu::Storage, gpu::Memory::Private,
                          "material albedo", gpu::TextureType::Tex2DArray, layers, gpu::fullMipCount(size)};
    materialAlbedo_ = device_.texture(desc);
    desc.label = "material surface";
    materialSurface_ = device_.texture(desc);
    std::vector<TerrainTextures::Layer> photographed = TerrainTextures::load(int(size));
    std::vector<std::unique_ptr<gpu::Buffer>> staging;   // kept until the copies have run
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(pipeline);
        enc->setTexture(0, materialAlbedo_.get());
        enc->setTexture(1, materialSurface_.get());
        enc->dispatchThreads(size, size, layers, 16, 16, 1);
        enc->end();
        auto blit = cmd.copyEncoder();
        for (const TerrainTextures::Layer& layer : photographed) {
            staging.push_back(device_.buffer(layer.albedo.size(), gpu::Memory::Shared, layer.albedo.data()));
            blit->copy(*staging.back(), 0, size * 4, *materialAlbedo_, uint32_t(layer.layer), 0);
            staging.push_back(device_.buffer(layer.surface.size(), gpu::Memory::Shared, layer.surface.data()));
            blit->copy(*staging.back(), 0, size * 4, *materialSurface_, uint32_t(layer.layer), 0);
        }
        blit->generateMipmaps(*materialAlbedo_);
        blit->generateMipmaps(*materialSurface_);
        blit->end();
    });
}

/// Terrain shadows and ambient occlusion from the heightmap, for the given light direction.
/// Built fully at startup; afterwards `rebakeTerrainLighting` refreshes the shadows in slices.
std::unique_ptr<gpu::Texture> Renderer::generateTerrainLighting(float3 light) {
    const uint32_t n = heightMap_->width();
    auto texture = device_.texture({n, n, gpu::PixelFormat::RGBA16Float, gpu::Sampled | gpu::Storage,
                                    gpu::Memory::Private, "terrain lighting"});
    float4 sun(light, TerrainConfig::metersPerCell);
    uint4 job{0, 1, 0, 0};   // all rows, with ambient occlusion
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(*terrainLightingPipeline_);
        enc->setTexture(0, heightMap_.get());
        enc->setTexture(1, texture.get());
        enc->setTexture(2, texture.get());
        enc->setBytes(0, sun);
        enc->setBytes(1, job);
        enc->dispatchThreads(n, n, 1, 16, 16, 1);
        enc->end();
    });
    return texture;
}

/// How much sunlight survives through the atmosphere, for every height and angle. Built once.
void Renderer::generateTransmittanceLUT(gpu::ComputePipeline& pipeline) {
    transmittanceLUT_ = device_.texture({256, 64, gpu::PixelFormat::RGBA16Float, gpu::Sampled | gpu::Storage,
                                         gpu::Memory::Private, "transmittance"});
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(pipeline);
        enc->setTexture(0, transmittanceLUT_.get());
        enc->dispatchThreads(256, 64, 1, 16, 16, 1);
        enc->end();
    });
}

/// Bakes tileable cloud noise into a 3D texture on the GPU.
void Renderer::generateCloudNoise(gpu::ComputePipeline& pipeline) {
    const uint32_t n = CloudConfig::noiseSize;
    cloudNoise_ = device_.texture({n, n, gpu::PixelFormat::RGBA8Unorm, gpu::Sampled | gpu::Storage, gpu::Memory::Private,
                                   "cloud noise", gpu::TextureType::Tex3D, n});
    runOnce(device_, [&](gpu::CommandBuffer& cmd) {
        auto enc = cmd.computeEncoder();
        enc->setPipeline(pipeline);
        enc->setTexture(0, cloudNoise_.get());
        enc->dispatchThreads(n, n, n, 8, 8, 4);
        enc->end();
    });
}

/// Two triangles per grid cell. Indices refer to grid points (z * verticesPerSide + x);
/// the vertex shader turns them back into a position, so no vertex buffer is needed.
void Renderer::makeTerrainIndices() {
    const uint32_t cells = TerrainConfig::cellsPerSide, side = TerrainConfig::verticesPerSide;
    std::vector<uint32_t> p(size_t(cells) * cells * 6);
    size_t k = 0;
    for (uint32_t z = 0; z < cells; z++) {
        for (uint32_t x = 0; x < cells; x++) {
            uint32_t i0 = z * side + x, i1 = i0 + 1, i2 = i0 + side, i3 = i2 + 1;
            p[k] = i0; p[k + 1] = i2; p[k + 2] = i1;
            p[k + 3] = i1; p[k + 4] = i2; p[k + 5] = i3;
            k += 6;
        }
    }
    terrainIndices_ = device_.buffer(p.size() * 4, gpu::Memory::Shared, p.data());
    terrainIndexCount_ = uint32_t(p.size());
}

// ---------------------------------------------------------------------------
// Per frame
// ---------------------------------------------------------------------------

gpu::Texture& Renderer::ensureTarget(std::unique_ptr<gpu::Texture>& texture, uint32_t width, uint32_t height,
                                     gpu::PixelFormat format) {
    if (!texture || texture->width() != width || texture->height() != height)
        texture = device_.texture({width, height, format, gpu::Sampled | gpu::RenderTarget, gpu::Memory::Private});
    return *texture;
}

/// Dynamic resolution: render fewer pixels when frames get close to the budget, more when
/// there's room. Steps of 5% (and a dead zone) so render targets are rarely recreated.
void Renderer::adjustRenderScale() {
    double ms = lastGPUTime_.load();
    if (ms <= 0 || frameIndex_ <= 60) return;   // ignore the first frames (shader warm-up spikes)
    if (scaleCooldown_ > 0) {
        scaleCooldown_--;
        return;
    }
    if (ms > TAAConfig::targetFrameMs * 1.05 && renderScale_ > TAAConfig::minRenderScale + 0.001f) {
        renderScale_ = std::max(renderScale_ - 0.05f, TAAConfig::minRenderScale);
        scaleCooldown_ = 30;
        std::printf("Dynamic resolution: %.2f (GPU %.1f ms)\n", renderScale_, ms);
    } else if (ms < TAAConfig::targetFrameMs * 0.8 && renderScale_ < TAAConfig::maxRenderScale - 0.001f) {
        renderScale_ = std::min(renderScale_ + 0.05f, TAAConfig::maxRenderScale);
        scaleCooldown_ = 60;
        std::printf("Dynamic resolution: %.2f (GPU %.1f ms)\n", renderScale_, ms);
    }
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

/// Mountain shadows follow the light: once it has moved more than ~0.2°, re-bake the shadow
/// heights into the back copy, one slice of rows per frame, then swap it to the front.
void Renderer::rebakeTerrainLighting(gpu::ComputeEncoder& encoder) {
    if (!rebake_ && dot(lightDirection_, bakedLightDirection_) < std::cos(0.2f * kPi / 180)) {
        rebake_ = Rebake{lightDirection_, 0};
    }
    if (!rebake_) return;
    Rebake job = *rebake_;
    const uint32_t n = heightMap_->width();
    const uint32_t rows = (n + rebakeSlices - 1) / rebakeSlices;
    const uint32_t first = uint32_t(job.slice) * rows;
    const uint32_t count = std::min(rows, n - first);
    float4 sun(job.direction, TerrainConfig::metersPerCell);
    uint4 params{first, 0, 0, 0};   // these rows only, keep the existing AO
    encoder.setPipeline(*terrainLightingPipeline_);
    encoder.setTexture(0, heightMap_.get());
    encoder.setTexture(1, terrainLightingTextures_[1 - terrainLightingFront_].get());
    encoder.setTexture(2, terrainLightingTextures_[terrainLightingFront_].get());
    encoder.setBytes(0, sun);
    encoder.setBytes(1, params);
    encoder.dispatchThreads(n, count, 1, 16, 16, 1);
    job.slice++;
    if (job.slice >= rebakeSlices) {
        terrainLightingFront_ = 1 - terrainLightingFront_;
        bakedLightDirection_ = job.direction;
        rebake_.reset();
    } else {
        rebake_ = job;
    }
}

/// Fits one sun-view orthographic box per cascade around a slice of the camera's view.
/// Each box is a bounding sphere of the slice (so its size doesn't change as the camera turns)
/// and is snapped to whole shadow texels (so shadow edges don't shimmer as the camera moves).
ShadowUniforms Renderer::shadowCascades(float aspect) const {
    float3 L = lightDirection_;
    float4x4 invView = camera.viewMatrix().inverse();
    float3 forward = -normalize(invView.columns[2].xyz());
    float3 eyePos = camera.position();
    float tanHalf = std::tan(kPi / 6);
    float3 up = std::abs(L.y) > 0.99f ? float3(1, 0, 0) : float3(0, 1, 0);
    ShadowUniforms result;
    float nearZ = 0.5f;
    for (size_t i = 0; i < ShadowConfig::splits.size(); i++) {
        float farZ = ShadowConfig::splits[i];
        float mid = (nearZ + farZ) / 2;
        float3 center = eyePos + forward * mid;
        float halfH = tanHalf * farZ, halfW = halfH * aspect;
        float radius = std::ceil(std::sqrt((farZ - mid) * (farZ - mid) + halfH * halfH + halfW * halfW) * ShadowConfig::margin[i]);
        float4x4 view = float4x4::lookAt(center + L * ShadowConfig::casterReach, center, up);
        float4x4 vp = float4x4::orthographic(radius, 0, ShadowConfig::casterReach + radius) * view;
        // Snap: move the projection so the world origin lands exactly on a texel.
        float res = float(ShadowConfig::resolution);
        float4 origin = vp * float4(0, 0, 0, 1);
        float tx = origin.x * res / 2, ty = origin.y * res / 2;
        vp.columns[3].x += (std::round(tx) - tx) * 2 / res;
        vp.columns[3].y += (std::round(ty) - ty) * 2 / res;
        result.cascades[i] = vp;
        result.texel[int(i)] = 2 * radius / res;
        nearZ = farZ;
    }
    result.splits = {ShadowConfig::splits[0], ShadowConfig::splits[1], ShadowConfig::splits[2], 0};
    result.texel.w = 0;
    return result;
}

/// The grade for this moment: warmer around sunrise and sunset, flatter, cooler and less
/// saturated in storms, slightly cooler at night. Neutral when post effects are off.
Grading Renderer::currentGrading(int bloomLevels) const {
    if (!postEffects) {
        return {{1, 1, 1, 0}, {1, 1, 0, 0}, {1, 1, 1, 0}, {1, 1, 1, float(bloomLevels)}};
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
        float4(mix(float3::repeating(1), GradingConfig::highlightTint, toneDown), float(bloomLevels)),
    };
}

/// Bloom: shrink the image in steps, then rebuild it upwards adding each level back in.
/// Leaves the result (the sum of all levels) in bloomMips[0].
void Renderer::encodeBloom(gpu::CommandBuffer& commandBuffer, gpu::Texture& source) {
    // Start at a quarter of the screen size: the glow is soft anyway, and reading the full-size
    // image at half resolution was most of the cost.
    uint32_t w = source.width() / 4, h = source.height() / 4;
    if (bloomMips_.empty() || bloomMips_[0]->width() != w || bloomMips_[0]->height() != h) {
        bloomMips_.clear();
        uint32_t mw = w, mh = h;
        while (int(bloomMips_.size()) < GradingConfig::bloomLevels && mw >= 8 && mh >= 8) {
            bloomMips_.push_back(device_.texture({mw, mh, hdrFormat, gpu::Sampled | gpu::RenderTarget,
                                                  gpu::Memory::Private, "bloom"}));
            mw /= 2;
            mh /= 2;
        }
    }
    auto pass = [&](gpu::Texture& target, gpu::Texture& src, gpu::RenderPipeline& pipeline, bool load, bool first) {
        gpu::RenderPassDesc d;
        d.colors[0].texture = &target;
        d.colors[0].load = load ? gpu::LoadAction::Load : gpu::LoadAction::DontCare;
        d.colors[0].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(d);
        BloomParams params{{first ? 1.0f : 0.0f, 1, 1 / float(src.width()), 1 / float(src.height())},
                           {1 / float(target.width()), 1 / float(target.height()), 0, 0}};
        enc->setPipeline(pipeline);
        enc->setTexture(gpu::Stage::Fragment, 0, &src);
        enc->setBytes(gpu::Stage::Fragment, 0, params);
        enc->draw(3);
        enc->end();
    };
    for (size_t i = 0; i < bloomMips_.size(); i++) {
        pass(*bloomMips_[i], i == 0 ? source : *bloomMips_[i - 1], *bloomDownPipeline_, false, i == 0);
    }
    for (int i = int(bloomMips_.size()) - 2; i >= 0; i--) {
        pass(*bloomMips_[size_t(i)], *bloomMips_[size_t(i) + 1], *bloomUpPipeline_, true, false);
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

/// Draws the trees inside `view` (0: camera, 1-3: shadow cascades): an indexed instanced draw per
/// model, or the procedural conifer. The pipeline and uniforms (buffer 0) are already set.
void Renderer::drawTrees(gpu::RenderEncoder& enc, int view) {
    int types = treeMeshes_ ? int(treeMeshes_->parts.size()) : 1;
    int firstSlot = view * types;   // this view's first (type) block in culledTrees / culledTreeArgs
    if (!treeMeshes_) {
        enc.setBuffer(gpu::Stage::Vertex, 1, culledTrees_.get(), size_t(firstSlot) * treeCapacity_ * 32);
        enc.drawIndirect(*culledTreeArgs_, size_t(firstSlot) * 20);
        return;
    }
    enc.setBuffer(gpu::Stage::Vertex, 2, treeMeshes_->vertices.get());
    enc.setTexture(gpu::Stage::Fragment, view == 0 ? 5 : 0, treeMeshes_->textures[0].get());
    for (int t = 0; t < types; t++) {
        enc.setBuffer(gpu::Stage::Vertex, 1, culledTrees_.get(), size_t(firstSlot + t) * treeCapacity_ * 32);
        enc.drawIndexedIndirect(*treeMeshes_->indices, *culledTreeArgs_, size_t(firstSlot + t) * 20);
    }
}

/// Draws the grass clumps placed this frame: an indexed instanced draw per clump type.
/// The pipeline and uniforms are already set; `textureSlot` is where the fragment stage reads the cards.
void Renderer::drawGrassClumps(gpu::RenderEncoder& enc, uint32_t textureSlot) {
    if (!grassMeshes_) return;
    enc.setBuffer(gpu::Stage::Vertex, 2, grassMeshes_->vertices.get());
    for (size_t t = 0; t < grassMeshes_->parts.size(); t++) {
        enc.setTexture(gpu::Stage::Fragment, textureSlot, grassMeshes_->textures[size_t(grassMeshes_->parts[t].texture)].get());
        enc.setBuffer(gpu::Stage::Vertex, 1, grassBlades_[0].get(), t * VegetationConfig::grassClumpCapacity * 32);
        enc.drawIndexedIndirect(*grassMeshes_->indices, *grassArgs_[0], t * 20);
    }
}

/// Encodes a full frame into `output`. Everything up to step 6 is linear HDR:
/// 0. sky view table and cloud shadow map, 1. sky + terrain (+ lightning) into the scene target,
/// 2. water (copies the scene, shading water where it's in front) into the HDR target,
/// 3. clouds and rain shafts ray-marched at reduced resolution, 4. clouds blended on top,
/// 5. TAA (temporal anti-aliasing), 6. rain streaks, 7. average brightness for auto-exposure,
/// 8. bloom, 9. tone mapping to `output`.
void Renderer::encodeFrame(gpu::CommandBuffer& commandBuffer, gpu::Texture& output) {
    double nowSeconds = fixedClock_ ? *fixedClock_ : now();
    float dt = std::min(float(nowSeconds - lastTime_), 0.1f);
    lastTime_ = nowSeconds;
    float time = float(nowSeconds);
    weather.update(nowSeconds, dt);
    updateExposure(dt);
    timeOfDay.update(dt);
    updateLights();

    // Everything up to TAA renders at the reduced internal resolution.
    const uint32_t outputWidth = output.width(), outputHeight = output.height();
    const uint32_t width = std::max(uint32_t(float(outputWidth) * renderScale_), 1u);
    const uint32_t height = std::max(uint32_t(float(outputHeight) * renderScale_), 1u);
    if (!depthTarget_ || depthTarget_->width() != width || depthTarget_->height() != height) {
        // Later passes read the scene depth.
        depthTarget_ = device_.texture({width, height, depthFormat, gpu::RenderTarget | gpu::Sampled,
                                        gpu::Memory::Private, "depth"});
    }
    gpu::Texture& depth = *depthTarget_;
    float4x4 projection = float4x4::perspective(kPi / 3, float(width) / float(std::max(height, 1u)), 0.5f, 6000);
    float4x4 unjitteredViewProjection = projection * camera.viewMatrix();
    // Shift the whole image by a sub-pixel amount that changes every frame; TAA averages the results.
    frameIndex_++;
    int j = frameIndex_ % TAAConfig::jitterFrames + 1;
    float2 jitter{halton(j, 2) - 0.5f, halton(j, 3) - 0.5f};   // in render pixels
    float4x4 jittered = projection;
    jittered.columns[2].x += jitter.x * 2 / float(width);
    jittered.columns[2].y += jitter.y * 2 / float(height);
    float4x4 viewProjection = jittered * camera.viewMatrix();
    float4x4 invViewProjection = viewProjection.inverse();
    float3 cameraPosition = camera.position();
    float flash = weather.flash();
    bool underwater = cameraPosition.y < TerrainConfig::waterLevel;
    float shadowHalfExtent = CloudConfig::shadowHalfExtent(lightDirection_);

    uint32_t cw = std::max(width / CloudConfig::resolutionDivisor, 1u), ch = std::max(height / CloudConfig::resolutionDivisor, 1u);
    CloudUniforms clouds{
        invViewProjection,
        float4(cameraPosition, 1),
        float4(lightDirection_, 0),
        {CloudConfig::baseHeight, weather.cloudTop(), weather.cloudCoverage(), time},
        {float(cw), float(ch), float(depth.width()) / float(cw), float(depth.height()) / float(ch)},
        {weather.rain(), weather.cloudBrightness(), weather.cloudExtinction(), flash},
        float4(weather.flashPosition(), weather.hazeDensity()),
        float4(lightColor_, shadowHalfExtent),
        {TerrainConfig::sizeMeters / 2, TerrainConfig::metersPerCell, weather.shaftHaze(), float(frameIndex_ % 64)},
    };

    float daylight = clampf((sunDirection_.y + 0.1f) / 0.2f, 0, 1);   // how much the overcast glows: from the sun or the moon
    SkyUniforms sky{
        invViewProjection,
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

    WeatherUniforms weatherUniforms{
        viewProjection,
        float4(cameraPosition, time),
        {weather.rain(), RainConfig::boxHalfSize, CloudConfig::baseHeight, TerrainConfig::waterLevel},
        float4(weather.rainLight() * (0.03f + 0.97f * (1 - timeOfDay.nightAmount())), flash * 4),
    };

    VegetationUniforms vegetation{
        viewProjection,
        float4(cameraPosition, time),
        float4(lightDirection_, TerrainConfig::waterLevel),
        float4(lightColor_, weather.sunScale()),
        {TerrainConfig::sizeMeters / 2, TerrainConfig::metersPerCell, shadowHalfExtent, weather.ambientScale()},
        {VegetationConfig::windDirection.x, VegetationConfig::windDirection.y, weather.windStrength(), weather.hazeDensity()},
    };
    uint32_t maxBlades = uint32_t(VegetationConfig::maxBlades);

    // Grass blade count starts at zero every frame; the placement pass counts them up.
    {
        auto blit = commandBuffer.copyEncoder();
        if (grassMeshes_) {
            for (size_t t = 0; t < grassMeshes_->parts.size(); t++) blit->fill(*grassArgs_[0], t * 20 + 4, 4, 0);
        } else {
            for (auto& args : grassArgs_) blit->fill(*args, 4, 4, 0);
        }
        blit->end();
    }

    // 0. Sky view table (sky radiance in every direction), cloud shadow map, grass placement,
    //    and (when the light has moved) a slice of the mountain-shadow re-bake
    {
        auto enc = commandBuffer.computeEncoder();
        rebakeTerrainLighting(*enc);
        enc->setPipeline(*skyViewPipeline_);
        enc->setTexture(0, skyViewLUT_.get());
        enc->setTexture(1, transmittanceLUT_.get());
        enc->setBytes(0, sky);
        enc->dispatchThreads(skyViewLUT_->width(), skyViewLUT_->height(), 1, 16, 16, 1);
        enc->setPipeline(*cloudShadowPipeline_);
        enc->setTexture(0, cloudShadowMap_.get());
        enc->setTexture(1, cloudNoise_.get());
        enc->setBytes(0, clouds);
        enc->dispatchThreads(CloudConfig::shadowMapSize, CloudConfig::shadowMapSize, 1, 16, 16, 1);
        if (!underwater) {
            enc->setPipeline(*grassGeneratePipeline_);
            enc->setBytes(0, vegetation);
            enc->setBytes(4, maxBlades);
            enc->setTexture(0, heightMap_.get());
            enc->setTexture(1, cloudNoise_.get());
            if (grassMeshes_) {
                uint32_t capacity = uint32_t(VegetationConfig::grassClumpCapacity);
                enc->setBytes(4, capacity);
                enc->setBuffer(2, grassBlades_[0].get());
                enc->setBuffer(3, grassArgs_[0].get());
                float cellSize = VegetationConfig::grassClumpCell, radius = VegetationConfig::grassClumpRadius;
                uint32_t cells = uint32_t(std::ceil(2 * radius / cellSize));
                float4 params{cellSize, float(cells), 0, radius};
                enc->setBytes(1, params);
                enc->dispatchThreads(cells, cells, 1, 16, 16, 1);
            } else {
                for (size_t li = 0; li < VegetationConfig::grassLayers.size(); li++) {
                    const auto& layer = VegetationConfig::grassLayers[li];
                    enc->setBuffer(2, grassBlades_[li].get());
                    enc->setBuffer(3, grassArgs_[li].get());
                    uint32_t cells = uint32_t(std::ceil(2 * layer.outer / layer.cell));
                    float4 params{layer.cell, float(cells), layer.inner, layer.outer};
                    enc->setBytes(1, params);
                    enc->dispatchThreads(cells, cells, 1, 16, 16, 1);
                }
            }
        }
        enc->end();
    }

    // 0b. Object shadow map: trees into every cascade, grass into the nearest one
    ShadowUniforms fitted = shadowCascades(float(width) / float(std::max(height, 1u)));
    std::array<float4x4, 3> matrices = cascadeMatrices_ ? *cascadeMatrices_
                                                        : std::array<float4x4, 3>{fitted.cascades[0], fitted.cascades[1], fitted.cascades[2]};
    std::vector<int> redraw;
    for (int i = 0; i < 3; i++) {
        if (!cascadeMatrices_ || frameIndex_ % ShadowConfig::updateInterval[size_t(i)] == 0) {
            matrices[size_t(i)] = fitted.cascades[i];
            cascadeTexels_[size_t(i)] = fitted.texel[i];
            redraw.push_back(i);
        }
    }
    cascadeMatrices_ = matrices;
    ShadowUniforms shadows{{matrices[0], matrices[1], matrices[2]}, fitted.splits,
                           {cascadeTexels_[0], cascadeTexels_[1], cascadeTexels_[2], 0}};

    // Tree culling: for the camera and each cascade, keep only the trees inside its view.
    {
        auto blit = commandBuffer.copyEncoder();
        blit->copy(*treeArgsZero_, 0, *culledTreeArgs_, 0, treeArgsZero_->size());
        blit->end();
        auto enc = commandBuffer.computeEncoder();
        float4x4 cullViews[treeViews] = {viewProjection, matrices[0], matrices[1], matrices[2]};
        uint4 cullInfo{uint32_t(treeCapacity_), uint32_t(treeTypes_), uint32_t(treeViews), treeMeshes_ ? 1u : 0u};
        enc->setPipeline(*treeCullPipeline_);
        enc->setBuffer(0, trees_.get());
        enc->setBuffer(1, culledTrees_.get());
        enc->setBuffer(2, culledTreeArgs_.get());
        enc->setBytes(3, cullViews, sizeof cullViews);
        enc->setBytes(4, cullInfo);
        enc->setBuffer(5, treeArgs_.get());
        enc->dispatchThreads(uint32_t(treeCapacity_), uint32_t(treeTypes_), 1, 64, 1, 1);
        enc->end();
    }
    for (int i : redraw) {
        gpu::RenderPassDesc pass;
        pass.depth.texture = shadowMap_.get();
        pass.depth.slice = uint32_t(i);
        pass.depth.load = gpu::LoadAction::Clear;
        pass.depth.clear = 1;
        pass.depth.store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        VegetationUniforms sunView = vegetation;
        sunView.viewProjection = matrices[size_t(i)];
        enc->setDepthBias(1, 2, 0.01f);   // keeps surfaces from shadowing themselves
        enc->setPipeline(*treeShadowPipeline_);
        enc->setBytes(gpu::Stage::Vertex, 0, sunView);
        drawTrees(*enc, i + 1);
        if (i == 0 && !underwater) {
            // Only the near grass layer: blade shadows can't be seen further away.
            enc->setPipeline(*grassShadowPipeline_);
            enc->setTexture(gpu::Stage::Vertex, 0, cloudNoise_.get());
            if (grassMeshes_) {
                drawGrassClumps(*enc, 0);
            } else {
                enc->setBuffer(gpu::Stage::Vertex, 1, grassBlades_[0].get());
                enc->setBytes(gpu::Stage::Vertex, 2, maxBlades);
                enc->drawIndirect(*grassArgs_[0], 0, gpu::Primitive::TriangleStrip);
            }
        }
        enc->end();
    }

    // 1. Sky, then terrain, then the lightning bolt added on top (depth-tested, so hills hide it)
    gpu::Texture& sceneColor = ensureTarget(sceneColorTarget_, width, height, hdrFormat);
    gpu::Texture& hdr = ensureTarget(hdrTarget_, width, height, hdrFormat);
    {
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &sceneColor;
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

        TerrainUniforms terrain{
            viewProjection,
            float4(cameraPosition, 1),
            float4(lightDirection_, 0),
            {float(TerrainConfig::verticesPerSide), TerrainConfig::metersPerCell, TerrainConfig::waterLevel, shadowHalfExtent},
            float4(lightColor_, 1),
            {weather.rain(), weather.sunScale(), weather.ambientScale(), weather.hazeDensity()},
            float4(weather.flashPosition(), flash),
        };
        enc->setPipeline(*terrainPipeline_);
        enc->setTexture(gpu::Stage::Vertex, 0, heightMap_.get());
        enc->setBytes(gpu::Stage::Vertex, 1, terrain);
        enc->setBytes(gpu::Stage::Fragment, 1, terrain);
        enc->setTexture(gpu::Stage::Fragment, 0, cloudShadowMap_.get());
        enc->setTexture(gpu::Stage::Fragment, 1, skyViewLUT_.get());
        enc->setTexture(gpu::Stage::Fragment, 2, &terrainLighting());
        enc->setTexture(gpu::Stage::Fragment, 3, materialAlbedo_.get());
        enc->setTexture(gpu::Stage::Fragment, 4, materialSurface_.get());
        enc->setTexture(gpu::Stage::Fragment, 5, cloudNoise_.get());
        enc->setTexture(gpu::Stage::Fragment, 6, shadowMap_.get());
        enc->setBytes(gpu::Stage::Fragment, 2, shadows);
        enc->drawIndexed(*terrainIndices_, terrainIndexCount_);

        // Trees, then grass (one indirect draw each: the GPU decided how many instances).
        enc->setPipeline(*treePipeline_);
        enc->setBytes(gpu::Stage::Vertex, 0, vegetation);
        enc->setBytes(gpu::Stage::Fragment, 0, vegetation);
        enc->setTexture(gpu::Stage::Fragment, 0, cloudShadowMap_.get());
        enc->setTexture(gpu::Stage::Fragment, 1, skyViewLUT_.get());
        enc->setTexture(gpu::Stage::Fragment, 2, &terrainLighting());
        enc->setTexture(gpu::Stage::Fragment, 3, cloudNoise_.get());
        enc->setTexture(gpu::Stage::Fragment, 4, shadowMap_.get());
        enc->setBytes(gpu::Stage::Fragment, 1, shadows);
        drawTrees(*enc, 0);
        if (!underwater) {
            enc->setPipeline(*grassPipeline_);
            enc->setBytes(gpu::Stage::Vertex, 2, maxBlades);
            enc->setTexture(gpu::Stage::Vertex, 0, cloudNoise_.get());
            if (grassMeshes_) drawGrassClumps(*enc, 5);
            for (size_t li = 0; li < grassBlades_.size() && !grassMeshes_; li++) {
                enc->setBuffer(gpu::Stage::Vertex, 1, grassBlades_[li].get());
                enc->drawIndirect(*grassArgs_[li], 0, gpu::Primitive::TriangleStrip);
            }
        }

        if (weather.boltVisible()) {
            const auto& bolt = weather.bolt();
            enc->setPipeline(*boltPipeline_);
            enc->setBytes(gpu::Stage::Vertex, 0, weatherUniforms);
            enc->setBytes(gpu::Stage::Vertex, 1, bolt.data(), bolt.size() * sizeof(BoltSegment));
            enc->draw(6, uint32_t(bolt.size()));
        }
        enc->end();
    }

    // 2. Water, written to the HDR target along with the rest of the scene
    {
        WaterUniforms water{
            viewProjection,
            invViewProjection,
            float4(cameraPosition, time),
            float4(lightDirection_, TerrainConfig::waterLevel),
            float4(lightColor_, weather.hazeDensity()),
            {weather.rain(), weather.sunScale(), weather.ambientScale(), flash},
            {shadowHalfExtent, TerrainConfig::sizeMeters / 2, weather.waveEnergy(), TerrainConfig::metersPerCell},
        };
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &hdr;
        pass.colors[0].load = gpu::LoadAction::DontCare;
        pass.colors[0].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*waterPipeline_);
        enc->setBytes(gpu::Stage::Fragment, 0, water);
        enc->setTexture(gpu::Stage::Fragment, 0, &sceneColor);
        enc->setTexture(gpu::Stage::Fragment, 1, &depth);
        enc->setTexture(gpu::Stage::Fragment, 2, shoreDistance_.get());
        enc->setTexture(gpu::Stage::Fragment, 3, cloudNoise_.get());
        enc->setTexture(gpu::Stage::Fragment, 4, cloudShadowMap_.get());
        enc->setTexture(gpu::Stage::Fragment, 5, heightMap_.get());
        enc->setTexture(gpu::Stage::Fragment, 6, skyViewLUT_.get());
        enc->setTexture(gpu::Stage::Fragment, 7, &terrainLighting());
        enc->setTexture(gpu::Stage::Fragment, 8, shadowMap_.get());
        enc->setBytes(gpu::Stage::Fragment, 1, shadows);
        enc->draw(3);
        enc->end();
    }

    // Under the water, the surface hides the sky: no clouds, rain shafts or rain streaks.
    if (!underwater) {
        // 3. Clouds and rain shafts into the low-res target
        gpu::Texture& cloudTarget = ensureTarget(cloudTarget_, cw, ch, gpu::PixelFormat::RGBA16Float);
        {
            gpu::RenderPassDesc pass;
            pass.colors[0].texture = &cloudTarget;
            pass.colors[0].load = gpu::LoadAction::DontCare;
            pass.colors[0].store = gpu::StoreAction::Store;
            auto enc = commandBuffer.renderEncoder(pass);
            enc->setPipeline(*cloudPipeline_);
            enc->setBytes(gpu::Stage::Fragment, 0, clouds);
            enc->setTexture(gpu::Stage::Fragment, 0, cloudNoise_.get());
            enc->setTexture(gpu::Stage::Fragment, 1, &depth);
            enc->setTexture(gpu::Stage::Fragment, 2, cloudShadowMap_.get());
            enc->setTexture(gpu::Stage::Fragment, 3, skyViewLUT_.get());
            enc->setTexture(gpu::Stage::Fragment, 4, &terrainLighting());
            enc->draw(3);
            enc->end();
        }
        // 4. Composite over the scene
        {
            gpu::RenderPassDesc pass;
            pass.colors[0].texture = &hdr;
            pass.colors[0].load = gpu::LoadAction::Load;
            pass.colors[0].store = gpu::StoreAction::Store;
            pass.depth.texture = &depth;
            pass.depth.load = gpu::LoadAction::Load;
            pass.depth.store = gpu::StoreAction::DontCare;
            auto enc = commandBuffer.renderEncoder(pass);
            enc->setPipeline(*compositePipeline_);
            enc->setTexture(gpu::Stage::Fragment, 0, &cloudTarget);
            enc->draw(3);
            enc->end();
        }
    }

    // 5. TAA: blend this frame into the full-resolution history (upscaling it); also write the display image
    bool wasValid = historyTargets_[0] && historyTargets_[0]->width() == outputWidth
                 && historyTargets_[0]->height() == outputHeight;
    gpu::Texture& historyRead = ensureTarget(historyTargets_[size_t(historyIndex_)], outputWidth, outputHeight, hdrFormat);
    gpu::Texture& historyWrite = ensureTarget(historyTargets_[size_t(1 - historyIndex_)], outputWidth, outputHeight, hdrFormat);
    gpu::Texture& display = ensureTarget(displayTarget_, outputWidth, outputHeight, hdrFormat);
    if (!wasValid) historyValid_ = false;
    {
        TAAUniforms taa{invViewProjection, previousViewProjection_,
                        {TAAConfig::newFrameWeight, historyValid_ ? 1.0f : 0.0f, jitter.x, jitter.y}};
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &historyWrite;
        pass.colors[0].load = gpu::LoadAction::DontCare;
        pass.colors[0].store = gpu::StoreAction::Store;
        pass.colors[1].texture = &display;
        pass.colors[1].load = gpu::LoadAction::DontCare;
        pass.colors[1].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*taaPipeline_);
        enc->setTexture(gpu::Stage::Fragment, 0, &hdr);
        enc->setTexture(gpu::Stage::Fragment, 1, &historyRead);
        enc->setTexture(gpu::Stage::Fragment, 2, &depth);
        enc->setBytes(gpu::Stage::Fragment, 0, taa);
        enc->draw(3);
        enc->end();
    }
    historyIndex_ = 1 - historyIndex_;
    historyValid_ = true;
    previousViewProjection_ = unjitteredViewProjection;

    // 6. Rain streaks on top: they move too fast to blend over several frames
    int drops = int(float(RainConfig::maxDrops) * weather.rain());
    if (!underwater && drops > 0 && cameraPosition.y - RainConfig::boxHalfSize < CloudConfig::baseHeight) {
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &display;
        pass.colors[0].load = gpu::LoadAction::Load;
        pass.colors[0].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*rainPipeline_);
        enc->setBytes(gpu::Stage::Vertex, 0, weatherUniforms);
        enc->setBytes(gpu::Stage::Fragment, 0, weatherUniforms);
        enc->draw(6, uint32_t(drops));
        enc->end();
    }

    // 7. Average brightness for next frame's exposure
    {
        auto enc = commandBuffer.computeEncoder();
        enc->setPipeline(*luminancePipeline_);
        enc->setTexture(0, &display);
        enc->setBuffer(0, luminanceBuffer_.get());
        enc->dispatchGroups(1, 1, 1, 16, 16, 1);
        enc->end();
    }

    // 8. Bloom from the final HDR image
    encodeBloom(commandBuffer, display);
    Grading grading = currentGrading(int(bloomMips_.size()));

    // 9. Tone map to the screen (with light sharpening and color grading)
    TonemapParams post{exposure_, TAAConfig::sharpening, timeOfDay.nightAmount(), 0};
    {
        gpu::RenderPassDesc pass;
        pass.colors[0].texture = &output;
        pass.colors[0].load = gpu::LoadAction::DontCare;
        pass.colors[0].store = gpu::StoreAction::Store;
        auto enc = commandBuffer.renderEncoder(pass);
        enc->setPipeline(*tonemapPipeline_);
        enc->setTexture(gpu::Stage::Fragment, 0, &display);
        enc->setTexture(gpu::Stage::Fragment, 1, bloomMips_.empty() ? &display : bloomMips_[0].get());
        enc->setBytes(gpu::Stage::Fragment, 1, grading);
        enc->setBytes(gpu::Stage::Fragment, 0, post);
        enc->draw(3);
        enc->end();
    }
}

}  // namespace leggara
