#pragma once

#include <array>
#include <atomic>
#include <memory>
#include <optional>
#include <vector>

#include "../assets/MeshAssets.h"
#include "../gpu/Gpu.h"
#include "../sim/Atmosphere.h"
#include "../sim/Camera.h"
#include "../sim/TimeOfDay.h"
#include "../sim/Weather.h"
#include "../vegetation/TreeGenerator.h"
#include "../vegetation/TreeGraph.h"
#include "Uniforms.h"

namespace leggara {

// Tunables, as in the `*Config` enums at the top of Renderer.swift.

namespace ExposureConfig {
/// Average brightness the auto-exposure aims for.
constexpr float key = 0.16f;
/// How far exposure follows the scene (1 = fully, 0 = fixed). Below 1, so storms still look dark.
constexpr float compensation = 0.7f;
/// How quickly exposure adapts, per second.
constexpr float adaptationRate = 1.5f;
}  // namespace ExposureConfig

namespace VegetationConfig {
constexpr int maxBlades = 150'000;   // per layer
/// Tree and bush instances over all types (each type gets an equal share of the slots).
constexpr int maxTrees = 64'000;
/// Bézier grass layers: one blade candidate per cell (m) between the inner and outer radius (m),
/// each blade drawn with `segments` curve segments. Dense and finely curved near the camera,
/// sparser, wider and simpler further out; neighbors cross-fade at their shared radius.
struct GrassLayer { float cell, inner, outer; int segments; };
constexpr std::array<GrassLayer, 3> grassLayers{{{0.11f, 0, 16, 6}, {0.22f, 16, 42, 3}, {0.48f, 42, 90, 2}}};
inline const float2 windDirection = [] {
    float l = std::sqrt(0.92f * 0.92f + 0.39f * 0.39f);
    return float2(0.92f / l, 0.39f / l);
}();
constexpr int treeVertices = 486;    // triangle list per tree (trunk + 5 branch tiers)
/// Flowers, seed heads and reeds from the grass clump models (when found), on top of the blades:
/// one clump candidate per cell (m) out to the radius (m) around the camera, and slots per type.
constexpr float grassClumpCell = 1.4f;
constexpr float grassClumpRadius = 80;
constexpr int grassClumpCapacity = 8192;
}  // namespace VegetationConfig

namespace ShadowConfig {
constexpr uint32_t resolution = 2048;
/// Far distance (m) of each cascade; trees cast into all (grass doesn't cast).
constexpr std::array<float, 3> splits{40, 150, 600};
/// How far behind the visible area (towards the sun) casters can be and still cast in.
constexpr float casterReach = 1500;
/// Redraw cascade i every updateInterval[i] frames. Trees and the sun don't move, so the far
/// cascades stay valid between updates (they keep the matrix they were drawn with); only the
/// nearest one, which follows the camera most closely, needs every frame.
constexpr std::array<int, 3> updateInterval{1, 2, 4};
/// Extra size for cascades that update less often, so they still cover the view in between.
constexpr std::array<float, 3> margin{1.0f, 1.1f, 1.1f};
}  // namespace ShadowConfig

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
/// The scene is rendered at a fraction of the screen resolution (per axis) and TAA rebuilds
/// the full-resolution image from the jittered frames over time (temporal upscaling).
/// In the app the fraction adapts to hold the frame time (dynamic resolution); snapshots use the default.
constexpr float renderScale = 0.75f;
constexpr float minRenderScale = 0.6f;
constexpr float maxRenderScale = 0.85f;
/// GPU time per frame the dynamic resolution aims to stay under (60 fps is 16.7 ms).
constexpr double targetFrameMs = 14.5;
/// How much of each new frame is blended into the history (lower = smoother, slower to react).
constexpr float newFrameWeight = 0.1f;
/// Strength of the sharpening applied when tone mapping.
constexpr float sharpening = 0.25f;
constexpr int jitterFrames = 16;
}  // namespace TAAConfig

namespace CloudConfig {
constexpr float baseHeight = 320;
constexpr uint32_t noiseSize = 128;
/// Clouds are ray-marched at 1/resolutionDivisor of the screen size, then upscaled.
constexpr uint32_t resolutionDivisor = 2;   // of the internal render size (which is already 75% of the screen)
/// Cloud shadow map resolution and the half-size (m) of the area it covers. Lookups follow the
/// sun ray down to y = 0, so the map must reach past the terrain by how far the sun ray drifts
/// sideways while dropping from the highest cloud top: the lower the sun, the further.
constexpr uint32_t shadowMapSize = 512;
float shadowHalfExtent(float3 light);
}  // namespace CloudConfig

namespace RainConfig {
constexpr int maxDrops = 10000;
/// Drops are drawn in a box of this half size (m) around the camera.
constexpr float boxHalfSize = 30;
}  // namespace RainConfig

namespace TerrainConfig {
constexpr float sizeMeters = 1024;
constexpr uint32_t cellsPerSide = 1024;   // 1 m grid spacing
constexpr uint32_t verticesPerSide = cellsPerSide + 1;
constexpr float metersPerCell = sizeMeters / float(cellsPerSide);
constexpr float waterLevel = 18;
}  // namespace TerrainConfig

/// Owns everything GPU-side; `encodeFrame` is the per-frame pass list (CLAUDE.md lists it).
class Renderer {
public:
    /// Compiles the shaders, loads the assets and bakes the one-time data (heightmap, materials,
    /// tree placement, shore distance...). Throws std::runtime_error ("Pipeline creation failed: …")
    /// if a shader doesn't compile.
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

    /// Dynamic resolution (window app): call with each finished frame's GPU time, and before
    /// encoding a frame.
    void reportGPUTime(double milliseconds) { lastGPUTime_.store(milliseconds); }
    void adjustRenderScale();
    float renderScale() const { return renderScale_; }

    float exposure() const { return exposure_; }
    /// Last measured average scene luminance (what auto-exposure aims from).
    float averageLuminance() const;
    /// Seconds since the renderer started (the clock the frames run on).
    double now() const;

    // --- Tree and bush types (vegetation/TreeGraph.h, edited in app/TreeEditor) --------------
    // The calls below replace GPU buffers the frames use: only call them while no frame is in
    // flight (the window app waits for the GPU first).

    /// The generated types (empty when the glTF models or the procedural conifer are drawn).
    const std::vector<TreeGraph>& treeTypes() const { return treeGraphs_; }
    /// Replaces the types, builds their meshes and places them again. `changed`: the only type
    /// whose graph changed (the others keep their meshes), or -1 to rebuild them all.
    void setTreeTypes(std::vector<TreeGraph> types, int changed = -1);
    /// Hand-planted trees on top of the scattered ones: x, z (m), type, scale.
    void setSpecimens(std::vector<float4> specimens);
    const std::vector<float4>& specimens() const { return specimens_; }
    /// Plants one of each type in a row through the camera's target (previews, snapshot --lineup).
    void plantLineup();
    struct TreeTypeStats {
        size_t triangles[treeLodLevels];   // per level of detail
        uint32_t placed;       // instances in the world
        float height;          // m, before scaling
    };
    std::vector<TreeTypeStats> treeTypeStats() const;

private:
    void updateLights();
    void updateExposure(float dt);
    void rebakeTerrainLighting(gpu::ComputeEncoder& encoder);
    ShadowUniforms shadowCascades(float aspect) const;
    Grading currentGrading(int bloomLevels) const;
    void encodeBloom(gpu::CommandBuffer& commandBuffer, gpu::Texture& source);
    void drawTrees(gpu::RenderEncoder& encoder, int view);
    void drawGrassBlades(gpu::RenderEncoder& encoder, size_t layers);
    void drawGrassClumps(gpu::RenderEncoder& encoder, uint32_t textureSlot);
    gpu::Texture& ensureTarget(std::unique_ptr<gpu::Texture>& texture, uint32_t width, uint32_t height,
                               gpu::PixelFormat format);

    // One-time setup (as the static generate… functions in Renderer.swift).
    void generateHeightMap(gpu::ComputePipeline& pipeline);
    void generateShoreDistance(gpu::Library& water);
    void generateCloudNoise(gpu::ComputePipeline& pipeline);
    std::unique_ptr<gpu::Texture> generateTerrainLighting(float3 light);
    void generateTransmittanceLUT(gpu::ComputePipeline& pipeline);
    void generateMaterials(gpu::ComputePipeline& pipeline);
    void placeTrees();
    void rebuildTrees();
    bool usesTreeMeshes() const { return treeMeshes_ || gltfTrees_; }
    void makeTerrainIndices();

    gpu::Device& device_;
    double lastTime_ = 0;
    std::optional<double> fixedClock_;

    /// Everything is rendered and lit in linear HDR and only tone mapped at the end. RG11B10 is a
    /// packed 32-bit float format: HDR range at half the memory traffic of 16-bit RGBA (no alpha needed).
    static constexpr gpu::PixelFormat hdrFormat = gpu::PixelFormat::RG11B10Float;
    static constexpr gpu::PixelFormat depthFormat = gpu::PixelFormat::Depth32Float;

    std::unique_ptr<gpu::Library> terrainLibrary_, cloudLibrary_, weatherLibrary_, waterLibrary_, skyLibrary_,
        postLibrary_, vegetationLibrary_, materialLibrary_;

    // Terrain
    std::unique_ptr<gpu::RenderPipeline> terrainPipeline_;
    std::unique_ptr<gpu::Buffer> terrainIndices_;
    uint32_t terrainIndexCount_ = 0;
    std::unique_ptr<gpu::Texture> heightMap_;
    /// Per heightmap point: shadow height (r), shadow caster distance (g), ambient occlusion (b).
    /// Two copies: shaders read the front one while the back one is re-baked for the moving sun,
    /// a slice of rows per frame, then they swap.
    std::array<std::unique_ptr<gpu::Texture>, 2> terrainLightingTextures_;
    int terrainLightingFront_ = 0;
    gpu::Texture& terrainLighting() const { return *terrainLightingTextures_[terrainLightingFront_]; }
    std::unique_ptr<gpu::ComputePipeline> terrainLightingPipeline_;
    float3 bakedLightDirection_{0, 1, 0};
    struct Rebake { float3 direction; int slice; };
    std::optional<Rebake> rebake_;
    static constexpr int rebakeSlices = 8;
    /// Terrain materials (grass, rock, sand, dirt, snow, wet sand): color + AO, and normal/roughness/height.
    /// Photographed textures where available (TerrainTextures), procedural otherwise.
    std::unique_ptr<gpu::Texture> materialAlbedo_, materialSurface_;

    // Clouds
    std::unique_ptr<gpu::RenderPipeline> cloudPipeline_, compositePipeline_;
    std::unique_ptr<gpu::Texture> cloudNoise_, cloudTarget_, cloudShadowMap_;
    std::unique_ptr<gpu::ComputePipeline> cloudShadowPipeline_;

    // Water
    std::unique_ptr<gpu::RenderPipeline> waterPipeline_;
    std::unique_ptr<gpu::Texture> shoreDistance_;
    /// The opaque scene is drawn here first so the water can see (and refract) what's below it.
    std::unique_ptr<gpu::Texture> sceneColorTarget_;

    // Vegetation
    std::unique_ptr<gpu::ComputePipeline> grassGeneratePipeline_, clumpGeneratePipeline_;
    std::unique_ptr<gpu::RenderPipeline> grassPipeline_, clumpPipeline_, treeMeshPipeline_, coniferPipeline_;
    /// One Bézier blade list per grass layer, each with its own indirect draw arguments (the GPU
    /// writes the instance count). Separate so shadows can use just the near layers.
    std::vector<std::unique_ptr<gpu::Buffer>> grassBlades_, grassArgs_;
    /// Flower and reed clump models (none: blades only). `clumps` holds one block of
    /// `grassClumpCapacity` slots per clump type, `clumpArgs` one indexed draw per type.
    std::optional<MeshSet> grassMeshes_;
    std::unique_ptr<gpu::Buffer> clumps_, clumpArgs_;
    std::unique_ptr<gpu::Buffer> trees_;
    /// Placement counts, 5 words (20 bytes) per tree type (the layout of an indexed draw; the
    /// second word, the instance count, is what trees_generate counts up).
    std::unique_ptr<gpu::Buffer> treeArgs_;
    /// The generated tree types (TreeGraph → TreeGenerator): one mesh part per type and level of
    /// detail (type-major), all textured from `treeAtlas`. Without generated types, the glTF
    /// models from resources/mesh (`gltfTrees`), and without those the procedural conifer.
    std::optional<MeshSet> treeMeshes_, gltfTrees_;
    std::vector<TreeGraph> treeGraphs_;
    std::vector<std::array<TreeMeshData, treeLodLevels>> treeMeshCache_;
    std::unique_ptr<gpu::Texture> treeAtlas_;
    const gpu::Texture* treeTexture_ = nullptr;
    /// Per type: TreeTypeInfo (bounds, colors, habitat...), read by placement, culling and drawing.
    std::vector<TreeTypeInfo> treeInfos_;
    std::unique_ptr<gpu::Buffer> treeTypeBuffer_;
    std::unique_ptr<gpu::ComputePipeline> treeGeneratePipeline_, treePlantPipeline_;
    std::vector<float4> specimens_;
    std::vector<uint32_t> treePlaced_;
    /// Slots per tree type in `trees`: type k's instances start at k * treeCapacity.
    int treeCapacity_ = 0;
    int treeTypes_ = 1;
    /// Mesh parts per type (treeLodLevels for the generated types; 1 for the glTF and procedural trees).
    int treeLods_ = 1;
    /// Per frame, the trees inside each view (0: camera, 1-3: shadow cascades), so no pass draws
    /// trees it can't see. Per view one block of `treeCapacity` slots per mesh part, and its draw arguments;
    /// `treeArgsZero` resets them (instance counts zero) before the cull pass counts them up.
    std::unique_ptr<gpu::ComputePipeline> treeCullPipeline_;
    std::unique_ptr<gpu::Buffer> culledTrees_, culledTreeArgs_, treeArgsZero_;
    static constexpr int treeViews = 4;

    // Object shadows (cascaded shadow map, sun's point of view)
    std::unique_ptr<gpu::Texture> shadowMap_;
    std::unique_ptr<gpu::RenderPipeline> treeMeshShadowPipeline_, coniferShadowPipeline_;
    std::optional<std::array<float4x4, 3>> cascadeMatrices_;   // the matrix each cascade was last drawn with
    std::array<float, 3> cascadeTexels_{0, 0, 0};

    // Rain and lightning
    std::unique_ptr<gpu::RenderPipeline> rainPipeline_, boltPipeline_;

    // Sky and HDR
    std::unique_ptr<gpu::RenderPipeline> skyPipeline_, tonemapPipeline_;
    std::unique_ptr<gpu::ComputePipeline> skyViewPipeline_, luminancePipeline_;
    std::unique_ptr<gpu::Texture> transmittanceLUT_, skyViewLUT_, hdrTarget_;
    std::unique_ptr<gpu::Buffer> luminanceBuffer_;
    float exposure_ = 1;

    // Bloom and color grading
    std::unique_ptr<gpu::RenderPipeline> bloomDownPipeline_, bloomUpPipeline_;
    std::vector<std::unique_ptr<gpu::Texture>> bloomMips_;

    // Temporal anti-aliasing
    std::unique_ptr<gpu::RenderPipeline> taaPipeline_;
    std::array<std::unique_ptr<gpu::Texture>, 2> historyTargets_;   // ping-pong: read one, write the other
    std::unique_ptr<gpu::Texture> displayTarget_, depthTarget_;
    int historyIndex_ = 0;
    bool historyValid_ = false;
    float4x4 previousViewProjection_;
    int frameIndex_ = 0;
    /// Current internal render scale (dynamic resolution) and the GPU time of the last finished frame.
    float renderScale_ = TAAConfig::renderScale;
    std::atomic<double> lastGPUTime_{0};
    int scaleCooldown_ = 0;

    /// The sun and moon this frame (LEGGARA_SUN pins the sun).
    float3 sunDirection_{0, 1, 0};
    float3 moonDirection_{0, -1, 0};
    /// The main light this frame: the sun by day, the moon by night (direction towards it, and its color).
    float3 lightDirection_ = normalize(float3(0.75f, 0.5f, 0.43f));
    float3 lightColor_{};
};

}  // namespace leggara
