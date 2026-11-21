import MetalKit
import simd

/// Must match `TerrainUniforms` in Terrain.metal.
struct TerrainUniforms {
    var viewProjection: float4x4
    var cameraPosition: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var params: SIMD4<Float>   // x: vertices per side, y: meters per cell, z: water level, w: cloud shadow map half extent
    var sunColor: SIMD4<Float> // rgb: sunlight at the ground (HDR, linear)
    var weather: SIMD4<Float>  // x: wetness, y: sun scale, z: ambient scale, w: haze density
    var flash: SIMD4<Float>    // xyz: lightning position, w: flash intensity
}

/// Must match `CloudUniforms` in Clouds.metal.
struct CloudUniforms {
    var invViewProjection: float4x4
    var cameraPosition: SIMD4<Float>
    var sunDirection: SIMD4<Float>
    var layer: SIMD4<Float>         // x: base, y: top, z: coverage, w: time
    var targetInfo: SIMD4<Float>    // xy: cloud target size, zw: cloud pixel -> depth pixel scale
    var weather: SIMD4<Float>       // x: rain, y: cloud brightness, z: extinction scale, w: flash
    var flashPosition: SIMD4<Float> // xyz: lightning position, w: haze density
    var sunColor: SIMD4<Float>      // rgb: sunlight at the ground, w: shadow map half extent
    var terrain: SIMD4<Float>       // x: terrain half size, y: meters per cell, z: light shaft haze
}

/// Must match `WaterUniforms` in Water.metal.
struct WaterUniforms {
    var viewProjection: float4x4
    var invViewProjection: float4x4
    var cameraPosition: SIMD4<Float>  // w: time
    var sunDirection: SIMD4<Float>    // w: water level
    var sunColor: SIMD4<Float>        // rgb: sunlight at the ground, w: haze density
    var weather: SIMD4<Float>         // x: rain, y: sun scale, z: ambient scale, w: flash
    var params: SIMD4<Float>          // x: shadow half extent, y: terrain half size, z: wave energy, w: meters per cell
}

/// Must match `SkyUniforms` in Sky.metal.
struct SkyUniforms {
    var invViewProjection: float4x4
    var cameraPosition: SIMD4<Float>
    var sunDirection: SIMD4<Float>    // w: sun disk visibility
    var sunColor: SIMD4<Float>
    var weather: SIMD4<Float>         // x: overcast, y: overcast radiance, z: flash, w: sun intensity
    var moonDirection: SIMD4<Float>   // w: moon intensity
    var night: SIMD4<Float>           // x: star visibility, y: sky rotation (rad), z: moon disk visibility, w: time
    var moonPhase: SIMD4<Float>       // x: lit fraction
}

enum ExposureConfig {
    /// Average brightness the auto-exposure aims for.
    static let key: Float = 0.16
    /// How far exposure follows the scene (1 = fully, 0 = fixed). Below 1, so storms still look dark.
    static let compensation: Float = 0.7
    /// How quickly exposure adapts, per second.
    static let adaptationRate: Float = 1.5
}

/// Must match `VegetationUniforms` in Vegetation.metal.
struct VegetationUniforms {
    var viewProjection: float4x4
    var cameraPosition: SIMD4<Float>   // w: time
    var sunDirection: SIMD4<Float>     // w: water level
    var sunColor: SIMD4<Float>         // w: sun scale
    var terrain: SIMD4<Float>          // x: half size, y: meters per cell, z: cloud shadow half extent, w: ambient scale
    var wind: SIMD4<Float>             // xy: direction, z: strength, w: haze density
}

enum VegetationConfig {
    static let maxBlades = 150_000   // per layer
    static let maxTrees = 40_000
    /// Grass layers: (cell size, inner radius, outer radius) in meters. Fine near, sparser further out.
    static let grassLayers: [(cell: Float, inner: Float, outer: Float)] = [(0.18, 0, 35), (0.45, 35, 90)]
    static let windDirection = simd_normalize(SIMD2<Float>(0.92, 0.39))
    static let bladeVertices = 7      // triangle strip per blade
    static let treeVertices = 486     // triangle list per tree (trunk + 5 branch tiers)
    /// Mesh grass (when the clump models are found): one clump candidate per cell (m) out to the
    /// radius (m) around the camera, and slots per clump type.
    static let grassClumpCell: Float = 1.4
    static let grassClumpRadius: Float = 80
    static let grassClumpCapacity = 8192
}

/// Must match `ShadowUniforms` (Terrain/Vegetation/Water.metal).
struct ShadowUniforms {
    var cascades: (float4x4, float4x4, float4x4)
    var splits: SIMD4<Float>
    var texel: SIMD4<Float>
}

enum ShadowConfig {
    static let resolution = 2048
    /// Far distance (m) of each cascade; trees cast into all, grass only into the first.
    static let splits: [Float] = [40, 150, 600]
    /// How far behind the visible area (towards the sun) casters can be and still cast in.
    static let casterReach: Float = 1500
    /// Redraw cascade i every updateInterval[i] frames. Trees and the sun don't move, so the far
    /// cascades stay valid between updates (they keep the matrix they were drawn with); only the
    /// nearest one, with the swaying grass, needs every frame.
    static let updateInterval = [1, 2, 4]
    /// Extra size for cascades that update less often, so they still cover the view in between.
    static let margin: [Float] = [1.0, 1.1, 1.1]
}

/// Must match `BloomParams` in Post.metal.
struct BloomParams {
    var source: SIMD4<Float>   // x: first downsample, y: upsample radius, zw: 1 / source size
    var target: SIMD4<Float>   // xy: 1 / target size
}

/// Must match `Grading` in Post.metal.
struct Grading {
    var whiteBalance: SIMD4<Float>
    var tone: SIMD4<Float>           // x: contrast, y: saturation, z: vignette, w: bloom strength
    var shadowTint: SIMD4<Float>
    var highlightTint: SIMD4<Float>  // w: number of bloom levels
}

enum GradingConfig {
    /// How much of the blurred bloom image is blended in (energy-conserving mix).
    static let bloomStrength: Float = 0.06
    static let bloomLevels = 5
    static let vignette: Float = 0.22
    static let contrast: Float = 1.06
    static let saturation: Float = 1.08
    /// Gentle split toning: slightly cool shadows, slightly warm highlights.
    static let shadowTint = SIMD3<Float>(0.96, 1.0, 1.05)
    static let highlightTint = SIMD3<Float>(1.04, 1.0, 0.95)
}

/// Must match `TAAUniforms` in Post.metal.
struct TAAUniforms {
    var invViewProjection: float4x4
    var prevViewProjection: float4x4
    var params: SIMD4<Float>   // x: weight of the new frame, y: history usable (1/0), zw: this frame's jitter (render pixels)
}

enum TAAConfig {
    /// The scene is rendered at a fraction of the screen resolution (per axis) and TAA rebuilds
    /// the full-resolution image from the jittered frames over time (temporal upscaling).
    /// In the app the fraction adapts to hold the frame time (dynamic resolution); snapshots use the default.
    static let renderScale: Float = 0.75
    static let minRenderScale: Float = 0.6
    static let maxRenderScale: Float = 0.85
    /// GPU time per frame the dynamic resolution aims to stay under (60 fps is 16.7 ms).
    static let targetFrameMs: Double = 14.5
    /// How much of each new frame is blended into the history (lower = smoother, slower to react).
    static let newFrameWeight: Float = 0.1
    /// Strength of the sharpening applied when tone mapping.
    static let sharpening: Float = 0.25
    static let jitterFrames = 16
}

/// Halton low-discrepancy sequence: spreads the sub-pixel jitter evenly over the pixel.
private func halton(_ index: Int, _ base: Int) -> Float {
    var f: Float = 1, r: Float = 0, i = index
    while i > 0 {
        f /= Float(base)
        r += f * Float(i % base)
        i /= base
    }
    return r
}

/// Must match `WeatherUniforms` in Weather.metal.
struct WeatherUniforms {
    var viewProjection: float4x4
    var cameraPosition: SIMD4<Float>  // w: time
    var rain: SIMD4<Float>            // x: intensity, y: drop box half size, z: cloud base, w: water level
    var light: SIMD4<Float>           // rgb: drop color, w: flash
}

enum CloudConfig {
    static let baseHeight: Float = 320
    static let noiseSize = 128
    /// Clouds are ray-marched at 1/resolutionDivisor of the screen size, then upscaled.
    static let resolutionDivisor = 2   // of the internal render size (which is already 75% of the screen)
    /// Cloud shadow map resolution and the half-size (m) of the area it covers. Lookups follow the
    /// sun ray down to y = 0, so the map must reach past the terrain by how far the sun ray drifts
    /// sideways while dropping from the highest cloud top: the lower the sun, the further.
    static let shadowMapSize = 512
    static func shadowHalfExtent(light L: SIMD3<Float>) -> Float {
        // Capped: with the sun near the horizon the drift gets huge, and those long, faint
        // shadows don't need full coverage.
        let drift = min(750 * simd_length(SIMD2(L.x, L.z)) / max(L.y, 0.1), 2500)
        return TerrainConfig.sizeMeters / 2 + drift + 50
    }
}

enum RainConfig {
    static let maxDrops = 10000
    /// Drops are drawn in a box of this half size (m) around the camera.
    static let boxHalfSize: Float = 30
}

enum TerrainConfig {
    static let sizeMeters: Float = 1024
    static let cellsPerSide = 1024                       // 1 m grid spacing
    static let verticesPerSide = cellsPerSide + 1
    static let metersPerCell = sizeMeters / Float(cellsPerSide)
    static let waterLevel: Float = 18
}

final class Renderer: NSObject, MTKViewDelegate {
    /// `LEGGARA_SUN=x,y,z` pins the light direction (debugging); otherwise the time of day drives it.
    static let sunOverride: SIMD3<Float>? = {
        if let v = ProcessInfo.processInfo.environment["LEGGARA_SUN"]?.split(separator: ",").compactMap({ Float($0) }),
           v.count == 3 {
            return simd_normalize(SIMD3(v[0], v[1], v[2]))
        }
        return nil
    }()
    let timeOfDay = TimeOfDay()
    /// The main light this frame: the sun by day, the moon by night (direction towards it, and its color).
    private(set) var lightDirection = simd_normalize(SIMD3<Float>(0.75, 0.5, 0.43))
    private(set) var lightColor = SIMD3<Float>(repeating: 0)

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let depthState: MTLDepthStencilState
    private let depthTestOnlyState: MTLDepthStencilState

    let camera = OrbitCamera()
    let weather = Weather()
    private let startTime = CACurrentMediaTime()
    private var lastTime = CACurrentMediaTime()
    /// Snapshot mode with `LEGGARA_FIXED_CLOCK=1`: the frame clock (seconds), advanced by 1/60 s
    /// per frame from a fixed start, so identical runs give identical images.
    private var fixedClock: Double? = nil

    // Terrain
    private let terrainPipeline: MTLRenderPipelineState
    private let terrainIndexBuffer: MTLBuffer
    private let terrainIndexCount: Int
    private let heightMap: MTLTexture
    /// Per heightmap point: shadow height (r), shadow caster distance (g), ambient occlusion (b).
    /// Two copies: shaders read the front one while the back one is re-baked for the moving sun,
    /// a slice of rows per frame, then they swap.
    private var terrainLightingTextures: [MTLTexture]
    private var terrainLightingFront = 0
    private var terrainLighting: MTLTexture { terrainLightingTextures[terrainLightingFront] }
    private let terrainLightingPipeline: MTLComputePipelineState
    private var bakedLightDirection = SIMD3<Float>(0, 1, 0)
    private var rebake: (direction: SIMD3<Float>, slice: Int)? = nil
    private static let rebakeSlices = 8
    /// Terrain materials (grass, rock, sand, dirt, snow, wet sand): color + AO, and normal/roughness/height.
    /// Photographed textures where available (`TerrainTextures`), procedural otherwise.
    private let materialAlbedo: MTLTexture
    private let materialSurface: MTLTexture

    // Clouds
    private let cloudPipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let cloudNoise: MTLTexture
    private var cloudTarget: MTLTexture?
    private let cloudShadowPipeline: MTLComputePipelineState
    private let cloudShadowMap: MTLTexture

    // Water
    private let waterPipeline: MTLRenderPipelineState
    private let shoreDistance: MTLTexture
    /// The opaque scene is drawn here first so the water can see (and refract) what's below it.
    private var sceneColorTarget: MTLTexture?
    private let colorPixelFormat: MTLPixelFormat

    // Vegetation
    private let grassGeneratePipeline: MTLComputePipelineState
    private let grassPipeline: MTLRenderPipelineState
    private let treePipeline: MTLRenderPipelineState
    /// One blade list per grass layer (near, far), each with its own indirect draw arguments
    /// (the GPU writes the instance count). Separate so shadows can use just the near layer.
    private let grassBlades: [MTLBuffer]
    private let grassArgs: [MTLBuffer]
    /// Grass clump models (nil: procedural blades). With them, grassBlades/grassArgs hold a single
    /// list: one block of `grassClumpCapacity` slots and one indexed draw per clump type.
    private let grassMeshes: MeshSet?
    private let trees: MTLBuffer
    /// Indirect draw arguments, 5 words (20 bytes) per tree type; the GPU writes the instance counts.
    private let treeArgs: MTLBuffer
    /// Tree models from resources/mesh (nil: the procedural conifer is drawn instead).
    private let treeMeshes: MeshSet?
    /// Slots per tree type in `trees`: type k's instances start at k * treeCapacity.
    private let treeCapacity: Int
    /// Per frame, the trees inside each view (0: camera, 1-3: shadow cascades), so no pass draws
    /// trees it can't see. Same layout per view as `trees`, and draw arguments as in `treeArgs`;
    /// `treeArgsZero` resets them (instance counts zero) before the cull pass counts them up.
    private let treeCullPipeline: MTLComputePipelineState
    private let culledTrees: MTLBuffer
    private let culledTreeArgs: MTLBuffer
    private let treeArgsZero: MTLBuffer
    private static let treeViews = 4

    // Object shadows (cascaded shadow map, sun's point of view)
    private let shadowMap: MTLTexture
    private let treeShadowPipeline: MTLRenderPipelineState
    private let grassShadowPipeline: MTLRenderPipelineState
    private var cascadeMatrices: [float4x4]? = nil   // the matrix each cascade was last drawn with
    private var cascadeTexels: [Float] = [0, 0, 0]

    // Rain and lightning
    private let rainPipeline: MTLRenderPipelineState
    private let boltPipeline: MTLRenderPipelineState

    // Sky and HDR
    /// Everything is rendered and lit in linear HDR and only tone mapped at the end. RG11B10 is a
    /// packed 32-bit float format: HDR range at half the memory traffic of 16-bit RGBA (no alpha needed).
    private let hdrFormat: MTLPixelFormat = .rg11b10Float
    private let skyPipeline: MTLRenderPipelineState
    private let skyViewPipeline: MTLComputePipelineState
    private let transmittanceLUT: MTLTexture
    private let skyViewLUT: MTLTexture
    private let skyDepthState: MTLDepthStencilState
    private var hdrTarget: MTLTexture?
    private let tonemapPipeline: MTLRenderPipelineState
    private let luminancePipeline: MTLComputePipelineState
    private let luminanceBuffer: MTLBuffer
    private var exposure: Float = 1
    /// Snapshots jump straight to the right exposure instead of adapting over a second or two.
    var adaptExposureInstantly = false

    // Bloom and color grading
    private let bloomDownPipeline: MTLRenderPipelineState
    private let bloomUpPipeline: MTLRenderPipelineState
    private var bloomMips: [MTLTexture] = []
    /// Bloom and color grading on/off (for comparing).
    var postEffects = true

    // Temporal anti-aliasing
    private let taaPipeline: MTLRenderPipelineState
    private var historyTargets: [MTLTexture?] = [nil, nil]   // ping-pong: read one, write the other
    private var displayTarget: MTLTexture?
    private var depthTarget: MTLTexture?
    private let depthFormat: MTLPixelFormat
    private var historyIndex = 0
    private var historyValid = false
    private var previousViewProjection = matrix_identity_float4x4
    private var frameIndex = 0
    /// Current internal render scale (dynamic resolution) and the GPU time of the last finished frame.
    private(set) var renderScale = TAAConfig.renderScale
    var dynamicResolution = true
    private let gpuTimeLock = NSLock()
    private var lastGPUTime: Double = 0

    /// Sky color for the current weather, used as the clear color.
    var skyClearColor: MTLClearColor {
        let c = weather.skyColor
        return MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: 1)
    }

    init?(device: MTLDevice, colorPixelFormat: MTLPixelFormat, depthPixelFormat: MTLPixelFormat) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.commandQueue = queue
        self.colorPixelFormat = colorPixelFormat
        self.depthFormat = depthPixelFormat
        weather.cloudBase = CloudConfig.baseHeight

        do {
            // Shaders are compiled from source at runtime (no offline Metal toolchain needed).
            let terrainLibrary = try Renderer.makeLibrary(device: device, named: "Terrain")
            let cloudLibrary = try Renderer.makeLibrary(device: device, named: "Clouds")
            let weatherLibrary = try Renderer.makeLibrary(device: device, named: "Weather")
            let waterLibrary = try Renderer.makeLibrary(device: device, named: "Water")
            let skyLibrary = try Renderer.makeLibrary(device: device, named: "Sky")
            let postLibrary = try Renderer.makeLibrary(device: device, named: "Post")

            func pipeline(_ library: MTLLibrary, _ vertex: String, _ fragment: String,
                          color: MTLPixelFormat, depth: MTLPixelFormat = .invalid,
                          blend: ((MTLRenderPipelineColorAttachmentDescriptor) -> Void)? = nil) throws -> MTLRenderPipelineState {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = library.entryPoint(vertex)
                desc.fragmentFunction = library.entryPoint(fragment)
                desc.colorAttachments[0].pixelFormat = color
                desc.depthAttachmentPixelFormat = depth
                if let blend, let attachment = desc.colorAttachments[0] {
                    attachment.isBlendingEnabled = true
                    attachment.rgbBlendOperation = .add
                    attachment.alphaBlendOperation = .add
                    attachment.sourceAlphaBlendFactor = .zero
                    attachment.destinationAlphaBlendFactor = .one
                    blend(attachment)
                }
                return try device.makeRenderPipelineState(descriptor: desc)
            }

            let hdr = MTLPixelFormat.rg11b10Float
            terrainPipeline = try pipeline(terrainLibrary, "terrain_vertex", "terrain_fragment",
                                           color: hdr, depth: depthPixelFormat)
            skyPipeline = try pipeline(skyLibrary, "sky_vertex", "sky_fragment", color: hdr, depth: depthPixelFormat)
            // Final pass: HDR -> exposure -> ACES -> sRGB on screen.
            tonemapPipeline = try pipeline(postLibrary, "post_vertex", "tonemap_fragment", color: colorPixelFormat)
            bloomDownPipeline = try pipeline(postLibrary, "post_vertex", "bloom_downsample", color: hdr)
            bloomUpPipeline = try pipeline(postLibrary, "post_vertex", "bloom_upsample", color: hdr) {
                $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .one   // add onto the larger level
            }
            // TAA writes two targets at once: the new history and the image to display.
            let taaDesc = MTLRenderPipelineDescriptor()
            taaDesc.vertexFunction = postLibrary.entryPoint("post_vertex")
            taaDesc.fragmentFunction = postLibrary.entryPoint("taa_fragment")
            taaDesc.colorAttachments[0].pixelFormat = hdr
            taaDesc.colorAttachments[1].pixelFormat = hdr
            taaPipeline = try device.makeRenderPipelineState(descriptor: taaDesc)
            // Water: full-screen pass that copies the scene and shades water where it's in front.
            waterPipeline = try pipeline(waterLibrary, "water_fullscreen_vertex", "water_fragment", color: hdr)
            let vegetationLibrary = try Renderer.makeLibrary(device: device, named: "Vegetation")
            let grassModels = MeshAssets.loadGrass(device: device, queue: queue)
            grassMeshes = grassModels
            if grassModels != nil {
                grassPipeline = try pipeline(vegetationLibrary, "grass_mesh_vertex", "grass_mesh_fragment", color: hdr, depth: depthPixelFormat)
            } else {
                grassPipeline = try pipeline(vegetationLibrary, "grass_vertex", "grass_fragment", color: hdr, depth: depthPixelFormat)
            }
            let meshes = MeshAssets.loadTrees(device: device, queue: queue)
            treeMeshes = meshes
            if meshes != nil {
                treePipeline = try pipeline(vegetationLibrary, "tree_mesh_vertex", "tree_mesh_fragment", color: hdr, depth: depthPixelFormat)
            } else {
                treePipeline = try pipeline(vegetationLibrary, "tree_vertex", "tree_fragment", color: hdr, depth: depthPixelFormat)
            }
            // Depth-only versions for the shadow map (same vertex shaders, the sun's view instead of the camera's).
            func depthOnly(_ vertex: String) throws -> MTLRenderPipelineState {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vegetationLibrary.entryPoint(vertex)
                desc.depthAttachmentPixelFormat = .depth32Float
                return try device.makeRenderPipelineState(descriptor: desc)
            }
            if meshes != nil {
                // Mesh trees need a fragment stage in the shadow pass too, for the leaf cut-outs.
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vegetationLibrary.entryPoint("tree_mesh_vertex")
                desc.fragmentFunction = vegetationLibrary.entryPoint("tree_mesh_shadow_fragment")
                desc.depthAttachmentPixelFormat = .depth32Float
                treeShadowPipeline = try device.makeRenderPipelineState(descriptor: desc)
            } else {
                treeShadowPipeline = try depthOnly("tree_vertex")
            }
            if grassModels != nil {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vegetationLibrary.entryPoint("grass_mesh_vertex")
                desc.fragmentFunction = vegetationLibrary.entryPoint("grass_mesh_shadow_fragment")
                desc.depthAttachmentPixelFormat = .depth32Float
                grassShadowPipeline = try device.makeRenderPipelineState(descriptor: desc)
            } else {
                grassShadowPipeline = try depthOnly("grass_vertex")
            }
            // Ray-march pass: writes (light, transmittance) into a half-res float target.
            cloudPipeline = try pipeline(cloudLibrary, "fullscreen_vertex", "clouds_fragment", color: .rgba16Float)
            // Composite: scene * transmittance + cloud light.
            compositePipeline = try pipeline(cloudLibrary, "fullscreen_vertex", "composite_fragment",
                                             color: hdr, depth: depthPixelFormat) {
                $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .sourceAlpha
            }
            // Lightning adds light on top of the scene.
            boltPipeline = try pipeline(weatherLibrary, "bolt_vertex", "bolt_fragment",
                                        color: hdr, depth: depthPixelFormat) {
                $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .one
            }
            // Rain drops are premultiplied-alpha streaks.
            // Drawn at full resolution after TAA, without depth (drops only exist close to the camera).
            rainPipeline = try pipeline(weatherLibrary, "rain_vertex", "rain_fragment", color: hdr) {
                $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .oneMinusSourceAlpha
            }

            func compute(_ library: MTLLibrary, _ name: String) throws -> MTLComputePipelineState {
                guard let fn = library.entryPoint(name) else {
                    throw NSError(domain: "Renderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing \(name)"])
                }
                return try device.makeComputePipelineState(function: fn)
            }
            guard let hm = Renderer.generateHeightMap(device: device, queue: queue,
                                                      pipeline: try compute(terrainLibrary, "generate_heightmap")),
                  let noise = Renderer.generateCloudNoise(device: device, queue: queue,
                                                          pipeline: try compute(cloudLibrary, "generate_cloud_noise")) else { return nil }
            heightMap = hm
            cloudNoise = noise
            terrainLightingPipeline = try compute(terrainLibrary, "terrain_lighting")
            let initialLight = Renderer.sunOverride ?? timeOfDay.sunDirection
            guard let lighting = Renderer.generateTerrainLighting(device: device, queue: queue, heightMap: hm,
                                                                  pipeline: terrainLightingPipeline, light: initialLight),
                  let lighting2 = Renderer.generateTerrainLighting(device: device, queue: queue, heightMap: hm,
                                                                   pipeline: terrainLightingPipeline, light: initialLight) else { return nil }
            terrainLightingTextures = [lighting, lighting2]
            bakedLightDirection = initialLight

            grassGeneratePipeline = try compute(vegetationLibrary, grassModels != nil ? "grass_mesh_generate" : "grass_generate")
            var grassArgsInit: [UInt32] = [UInt32(VegetationConfig.bladeVertices), 0, 0, 0]
            // Per type: index count, instance count, first index, base vertex, base instance (an
            // indexed draw). The procedural tree uses the first four words as a plain draw instead
            // (vertex count, instance count, first vertex, base instance), so its slots stay zero.
            var treeArgsInit: [UInt32]
            if let meshes {
                treeArgsInit = meshes.drawArguments
            } else {
                treeArgsInit = [UInt32(VegetationConfig.treeVertices), 0, 0, 0, 0]
            }
            let treeTypes = treeArgsInit.count / 5
            treeCapacity = VegetationConfig.maxTrees / treeTypes
            var bladeBuffers: [MTLBuffer] = [], argBuffers: [MTLBuffer] = []
            if let grassModels {
                let clumpArgs = grassModels.drawArguments
                guard let b = device.makeBuffer(length: grassModels.parts.count * VegetationConfig.grassClumpCapacity * 32,
                                                options: .storageModePrivate),
                      let a = device.makeBuffer(bytes: clumpArgs, length: clumpArgs.count * 4, options: .storageModeShared) else { return nil }
                bladeBuffers.append(b)
                argBuffers.append(a)
            }
            for _ in VegetationConfig.grassLayers where grassModels == nil {
                guard let b = device.makeBuffer(length: VegetationConfig.maxBlades * 32, options: .storageModePrivate),
                      let a = device.makeBuffer(bytes: &grassArgsInit, length: 16, options: .storageModeShared) else { return nil }
                bladeBuffers.append(b)
                argBuffers.append(a)
            }
            guard let treeBuffer = device.makeBuffer(length: VegetationConfig.maxTrees * 32, options: .storageModePrivate),
                  let tArgs = device.makeBuffer(bytes: &treeArgsInit, length: treeArgsInit.count * 4, options: .storageModeShared) else { return nil }
            grassBlades = bladeBuffers
            grassArgs = argBuffers
            trees = treeBuffer
            treeArgs = tArgs
            let viewArgs = Array(repeating: treeArgsInit, count: Renderer.treeViews).flatMap { $0 }
            guard let culled = device.makeBuffer(length: Renderer.treeViews * VegetationConfig.maxTrees * 32, options: .storageModePrivate),
                  let cArgs = device.makeBuffer(length: viewArgs.count * 4, options: .storageModePrivate),
                  let zero = device.makeBuffer(bytes: viewArgs, length: viewArgs.count * 4, options: .storageModeShared) else { return nil }
            culledTrees = culled
            culledTreeArgs = cArgs
            treeArgsZero = zero
            treeCullPipeline = try compute(vegetationLibrary, "trees_cull")
            try Renderer.placeTrees(device: device, queue: queue, heightMap: hm, noise: noise,
                                    pipeline: try compute(vegetationLibrary, "trees_generate"), trees: treeBuffer, args: tArgs,
                                    types: treeTypes)
            let materialLibrary = try Renderer.makeLibrary(device: device, named: "Materials")
            guard let materials = Renderer.generateMaterials(device: device, queue: queue,
                                                             pipeline: try compute(materialLibrary, "generate_material")) else { return nil }
            materialAlbedo = materials.albedo
            materialSurface = materials.surface
            guard let shore = Renderer.generateShoreDistance(
                device: device, queue: queue, heightMap: hm,
                initPipeline: try compute(waterLibrary, "shore_init"),
                jfaPipeline: try compute(waterLibrary, "shore_jfa"),
                finishPipeline: try compute(waterLibrary, "shore_finish"),
                fetchPipeline: try compute(waterLibrary, "shore_fetch")) else { return nil }
            shoreDistance = shore
            cloudShadowPipeline = try compute(cloudLibrary, "cloud_shadow_map")
            skyViewPipeline = try compute(skyLibrary, "sky_view_lut")
            luminancePipeline = try compute(postLibrary, "average_luminance")
            guard let tlut = Renderer.generateTransmittanceLUT(device: device, queue: queue,
                                                               pipeline: try compute(skyLibrary, "transmittance_lut")) else { return nil }
            transmittanceLUT = tlut
        } catch {
            print("Pipeline creation failed: \(error)"); return nil
        }

        let shadowDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float,
            width: CloudConfig.shadowMapSize, height: CloudConfig.shadowMapSize, mipmapped: false)
        shadowDesc.usage = [.shaderRead, .shaderWrite]
        shadowDesc.storageMode = .private
        guard let shadowMap = device.makeTexture(descriptor: shadowDesc) else { return nil }
        cloudShadowMap = shadowMap

        let shadowDesc2 = MTLTextureDescriptor()
        shadowDesc2.textureType = .type2DArray
        shadowDesc2.pixelFormat = .depth32Float
        shadowDesc2.width = ShadowConfig.resolution
        shadowDesc2.height = ShadowConfig.resolution
        shadowDesc2.arrayLength = ShadowConfig.splits.count
        shadowDesc2.usage = [.renderTarget, .shaderRead]
        shadowDesc2.storageMode = .private
        guard let sm = device.makeTexture(descriptor: shadowDesc2) else { return nil }
        self.shadowMap = sm

        let skyDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 200, height: 100, mipmapped: false)
        skyDesc.usage = [.shaderRead, .shaderWrite]
        skyDesc.storageMode = .private
        var initialLuminance = SIMD4<Float>(ExposureConfig.key, 0, 0, 0)
        guard let skyView = device.makeTexture(descriptor: skyDesc),
              let lumBuffer = device.makeBuffer(bytes: &initialLuminance, length: MemoryLayout<SIMD4<Float>>.stride,
                                                options: .storageModeShared) else { return nil }
        skyViewLUT = skyView
        luminanceBuffer = lumBuffer
        let skyDepthDesc = MTLDepthStencilDescriptor()
        skyDepthDesc.depthCompareFunction = .always
        skyDepthDesc.isDepthWriteEnabled = false
        guard let sds = device.makeDepthStencilState(descriptor: skyDepthDesc) else { return nil }
        skyDepthState = sds

        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .less
        depthDesc.isDepthWriteEnabled = true
        let testOnlyDesc = MTLDepthStencilDescriptor()
        testOnlyDesc.depthCompareFunction = .less
        testOnlyDesc.isDepthWriteEnabled = false
        guard let ds = device.makeDepthStencilState(descriptor: depthDesc),
              let ts = device.makeDepthStencilState(descriptor: testOnlyDesc),
              let tib = Renderer.makeTerrainIndices(device: device) else { return nil }
        depthState = ds
        depthTestOnlyState = ts
        terrainIndexBuffer = tib
        terrainIndexCount = tib.length / MemoryLayout<UInt32>.stride
        super.init()
    }

    private static func makeLibrary(device: MTLDevice, named name: String) throws -> MTLLibrary {
        guard let url = Bundle.module.url(forResource: name, withExtension: "metal") else {
            throw NSError(domain: "Renderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing \(name).metal"])
        }
        return try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
    }

    /// Fills a (vertices per side)² float texture with terrain heights on the GPU.
    private static func generateHeightMap(device: MTLDevice, queue: MTLCommandQueue,
                                          pipeline: MTLComputePipelineState) -> MTLTexture? {
        let side = TerrainConfig.verticesPerSide
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: side, height: side, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }

        var layout = SIMD2<Float>(TerrainConfig.metersPerCell, TerrainConfig.sizeMeters / 2)
        enc.setComputePipelineState(pipeline)
        enc.setTexture(texture, index: 0)
        enc.setBytes(&layout, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        enc.dispatchThreads(MTLSize(width: side, height: side, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    /// Signed distance (m) from every heightmap point to the nearest shoreline, positive in water (r),
    /// and the fetch: largest such distance within ~40 m (g).
    /// Built with jump flooding: seed the shoreline, then spread the nearest seed in passes of
    /// halving step size (512, 256, ... 1).
    private static func generateShoreDistance(device: MTLDevice, queue: MTLCommandQueue, heightMap: MTLTexture,
                                              initPipeline: MTLComputePipelineState,
                                              jfaPipeline: MTLComputePipelineState,
                                              finishPipeline: MTLComputePipelineState,
                                              fetchPipeline: MTLComputePipelineState) -> MTLTexture? {
        let n = heightMap.width
        let seedDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: n, height: n, mipmapped: false)
        seedDesc.usage = [.shaderRead, .shaderWrite]
        seedDesc.storageMode = .private
        let distDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: n, height: n, mipmapped: false)
        distDesc.usage = [.shaderRead, .shaderWrite]
        distDesc.storageMode = .private
        let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: n, height: n, mipmapped: false)
        outDesc.usage = [.shaderRead, .shaderWrite]
        outDesc.storageMode = .private
        guard var a = device.makeTexture(descriptor: seedDesc),
              var b = device.makeTexture(descriptor: seedDesc),
              let dist = device.makeTexture(descriptor: distDesc),
              let out = device.makeTexture(descriptor: outDesc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }

        let grid = MTLSize(width: n, height: n, depth: 1)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        var waterLevel = TerrainConfig.waterLevel

        enc.setComputePipelineState(initPipeline)
        enc.setTexture(heightMap, index: 0)
        enc.setTexture(a, index: 1)
        enc.setBytes(&waterLevel, length: MemoryLayout<Float>.stride, index: 0)
        enc.dispatchThreads(grid, threadsPerThreadgroup: group)

        var step = 1
        while step * 2 < n { step *= 2 }
        enc.setComputePipelineState(jfaPipeline)
        while step >= 1 {
            var s = Int32(step)
            enc.setTexture(a, index: 0)
            enc.setTexture(b, index: 1)
            enc.setBytes(&s, length: MemoryLayout<Int32>.stride, index: 0)
            enc.dispatchThreads(grid, threadsPerThreadgroup: group)
            swap(&a, &b)
            step /= 2
        }

        var params = SIMD2<Float>(TerrainConfig.waterLevel, TerrainConfig.metersPerCell)
        enc.setComputePipelineState(finishPipeline)
        enc.setTexture(a, index: 0)
        enc.setTexture(heightMap, index: 1)
        enc.setTexture(dist, index: 2)
        enc.setBytes(&params, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        enc.dispatchThreads(grid, threadsPerThreadgroup: group)

        // Second channel: fetch (how much open water is nearby), so ponds stay calm.
        var metersPerTexel = TerrainConfig.metersPerCell
        enc.setComputePipelineState(fetchPipeline)
        enc.setTexture(dist, index: 0)
        enc.setTexture(out, index: 1)
        enc.setBytes(&metersPerTexel, length: MemoryLayout<Float>.stride, index: 0)
        enc.dispatchThreads(grid, threadsPerThreadgroup: group)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return out
    }

    /// Draws the trees inside `view` (0: camera, 1-3: shadow cascades): an indexed instanced draw per
    /// model, or the procedural conifer. The pipeline and uniforms (buffer 0) are already set.
    private func drawTrees(_ enc: MTLRenderCommandEncoder, view: Int) {
        let types = treeMeshes?.parts.count ?? 1
        let firstSlot = view * types   // this view's first (type) block in culledTrees / culledTreeArgs
        guard let meshes = treeMeshes else {
            enc.setVertexBuffer(culledTrees, offset: firstSlot * treeCapacity * 32, index: 1)
            enc.drawPrimitives(type: .triangle, indirectBuffer: culledTreeArgs, indirectBufferOffset: firstSlot * 20)
            return
        }
        enc.setVertexBuffer(meshes.vertices, offset: 0, index: 2)
        enc.setFragmentTexture(meshes.textures[0], index: view == 0 ? 5 : 0)
        for t in 0..<types {
            enc.setVertexBuffer(culledTrees, offset: (firstSlot + t) * treeCapacity * 32, index: 1)
            enc.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: meshes.indices, indexBufferOffset: 0,
                                      indirectBuffer: culledTreeArgs, indirectBufferOffset: (firstSlot + t) * 20)
        }
    }

    /// Draws the grass clumps placed this frame: an indexed instanced draw per clump type.
    /// The pipeline and uniforms are already set; `textureIndex` is where the fragment stage reads the cards.
    private func drawGrassClumps(_ enc: MTLRenderCommandEncoder, textureIndex: Int) {
        guard let meshes = grassMeshes else { return }
        enc.setVertexBuffer(meshes.vertices, offset: 0, index: 2)
        for (t, part) in meshes.parts.enumerated() {
            enc.setFragmentTexture(meshes.textures[part.texture], index: textureIndex)
            enc.setVertexBuffer(grassBlades[0], offset: t * VegetationConfig.grassClumpCapacity * 32, index: 1)
            enc.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: meshes.indices, indexBufferOffset: 0,
                                      indirectBuffer: grassArgs[0], indirectBufferOffset: t * 20)
        }
    }

    /// Scatters the trees once (they don't move): one candidate per 4.5 m cell, kept where forests grow.
    private static func placeTrees(device: MTLDevice, queue: MTLCommandQueue, heightMap: MTLTexture, noise: MTLTexture,
                                   pipeline: MTLComputePipelineState, trees: MTLBuffer, args: MTLBuffer, types: Int) throws {
        var u = VegetationUniforms(viewProjection: matrix_identity_float4x4, cameraPosition: .zero,
                                   sunDirection: SIMD4(0, 1, 0, TerrainConfig.waterLevel), sunColor: .zero,
                                   terrain: [TerrainConfig.sizeMeters / 2, TerrainConfig.metersPerCell, 0, 0], wind: .zero)
        var maxTrees = UInt32(VegetationConfig.maxTrees / types)   // per type
        var typeCount = UInt32(types)
        let n = Int(TerrainConfig.sizeMeters / 4.5)
        guard let cmd = queue.makeCommandBuffer(), let enc = cmd.computeEncoder() else { return }
        enc.setComputePipelineState(pipeline)
        enc.setBytes(&u, length: MemoryLayout<VegetationUniforms>.stride, index: 0)
        enc.setBuffer(trees, offset: 0, index: 1)
        enc.setBuffer(args, offset: 0, index: 2)
        enc.setBytes(&maxTrees, length: 4, index: 3)
        enc.setBytes(&typeCount, length: 4, index: 4)
        enc.setTexture(heightMap, index: 0)
        enc.setTexture(noise, index: 1)
        enc.dispatchThreads(MTLSize(width: n, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        // Clamp in case more trees qualified than the buffer holds.
        var counts: [UInt32] = []
        for t in 0..<types {
            let count = args.contents().advanced(by: t * 20 + 4).assumingMemoryBound(to: UInt32.self)
            count.pointee = min(count.pointee, maxTrees)
            counts.append(count.pointee)
        }
        print("Trees placed: \(counts.reduce(0, +))" + (types > 1 ? " (\(counts.map(String.init).joined(separator: " + ")))" : ""))
    }

    /// Builds the six terrain materials (1024², with mipmaps for distant ground): procedural first,
    /// then the photographed texture sets overwrite the layers they cover.
    private static func generateMaterials(device: MTLDevice, queue: MTLCommandQueue,
                                          pipeline: MTLComputePipelineState) -> (albedo: MTLTexture, surface: MTLTexture)? {
        let size = 1024, layers = 6
        let desc = MTLTextureDescriptor()
        desc.textureType = .type2DArray
        desc.pixelFormat = .rgba8Unorm
        desc.width = size; desc.height = size
        desc.arrayLength = layers
        desc.mipmapLevelCount = Int(log2(Double(size))) + 1
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let albedo = device.makeTexture(descriptor: desc),
              let surface = device.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(albedo, index: 0)
        enc.setTexture(surface, index: 1)
        enc.dispatchThreads(MTLSize(width: size, height: size, depth: layers),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        guard let blit = cmd.makeBlitCommandEncoder() else { return nil }
        _ = TerrainTextures.upload(albedo: albedo, surface: surface, device: device, blit: blit)
        blit.generateMipmaps(for: albedo)
        blit.generateMipmaps(for: surface)
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return (albedo, surface)
    }

    /// Terrain shadows and ambient occlusion from the heightmap, for the given light direction.
    /// Built fully at startup; afterwards `rebakeTerrainLighting` refreshes the shadows in slices.
    private static func generateTerrainLighting(device: MTLDevice, queue: MTLCommandQueue, heightMap: MTLTexture,
                                                pipeline: MTLComputePipelineState, light: SIMD3<Float>) -> MTLTexture? {
        let n = heightMap.width
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }
        var sun = SIMD4<Float>(light, TerrainConfig.metersPerCell)
        var job = SIMD4<UInt32>(0, 1, 0, 0)   // all rows, with ambient occlusion
        enc.setComputePipelineState(pipeline)
        enc.setTexture(heightMap, index: 0)
        enc.setTexture(texture, index: 1)
        enc.setTexture(texture, index: 2)
        enc.setBytes(&sun, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        enc.setBytes(&job, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 1)
        enc.dispatchThreads(MTLSize(width: n, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    /// How much sunlight survives through the atmosphere, for every height and angle. Built once.
    private static func generateTransmittanceLUT(device: MTLDevice, queue: MTLCommandQueue,
                                                 pipeline: MTLComputePipelineState) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 64, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(texture, index: 0)
        enc.dispatchThreads(MTLSize(width: 256, height: 64, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    /// Bakes tileable cloud noise into a 3D texture on the GPU.
    private static func generateCloudNoise(device: MTLDevice, queue: MTLCommandQueue,
                                           pipeline: MTLComputePipelineState) -> MTLTexture? {
        let n = CloudConfig.noiseSize
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba8Unorm
        desc.width = n; desc.height = n; desc.depth = n
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.computeEncoder() else { return nil }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(texture, index: 0)
        enc.dispatchThreads(MTLSize(width: n, height: n, depth: n),
                            threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    /// Two triangles per grid cell. Indices refer to grid points (z * verticesPerSide + x);
    /// the vertex shader turns them back into a position, so no vertex buffer is needed.
    private static func makeTerrainIndices(device: MTLDevice) -> MTLBuffer? {
        let cells = TerrainConfig.cellsPerSide
        let side = TerrainConfig.verticesPerSide
        let count = cells * cells * 6
        guard let buffer = device.makeBuffer(length: count * MemoryLayout<UInt32>.stride, options: .storageModeShared) else { return nil }
        let p = buffer.contents().bindMemory(to: UInt32.self, capacity: count)
        var k = 0
        for z in 0..<cells {
            for x in 0..<cells {
                let i0 = UInt32(z * side + x), i1 = i0 + 1
                let i2 = i0 + UInt32(side), i3 = i2 + 1
                p[k] = i0; p[k + 1] = i2; p[k + 2] = i1
                p[k + 3] = i1; p[k + 4] = i2; p[k + 5] = i3
                k += 6
            }
        }
        return buffer
    }

    // MARK: - Drawing

    private func ensureTexture(_ texture: inout MTLTexture?, width: Int, height: Int, format: MTLPixelFormat) -> MTLTexture? {
        if texture?.width != width || texture?.height != height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            texture = device.makeTexture(descriptor: desc)
        }
        return texture
    }

    /// Dynamic resolution: render fewer pixels when frames get close to the budget, more when
    /// there's room. Steps of 5% (and a dead zone) so render targets are rarely recreated.
    private var scaleCooldown = 0
    private func adjustRenderScale() {
        gpuTimeLock.lock()
        let ms = lastGPUTime
        gpuTimeLock.unlock()
        guard ms > 0, frameIndex > 60 else { return }   // ignore the first frames (shader warm-up spikes)
        if scaleCooldown > 0 { scaleCooldown -= 1; return }
        if ms > TAAConfig.targetFrameMs * 1.05 && renderScale > TAAConfig.minRenderScale + 0.001 {
            renderScale = max(renderScale - 0.05, TAAConfig.minRenderScale)
            scaleCooldown = 30
            print(String(format: "Dynamic resolution: %.2f (GPU %.1f ms)", renderScale, ms))
        } else if ms < TAAConfig.targetFrameMs * 0.8 && renderScale < TAAConfig.maxRenderScale - 0.001 {
            renderScale = min(renderScale + 0.05, TAAConfig.maxRenderScale)
            scaleCooldown = 60
            print(String(format: "Dynamic resolution: %.2f (GPU %.1f ms)", renderScale, ms))
        }
    }

    /// Picks this frame's main light. The sun until it sets; then the moon. The switch happens when
    /// the sun's light at the ground has already faded to nothing, so it can't be seen.
    private var sunDirection = SIMD3<Float>(0, 1, 0)
    private var moonDirection = SIMD3<Float>(0, -1, 0)
    private func updateLights() {
        if let fixed = Renderer.sunOverride {
            sunDirection = fixed; moonDirection = -fixed
        } else {
            sunDirection = timeOfDay.sunDirection
            moonDirection = timeOfDay.moonDirection
        }
        let sun = Atmosphere.sunColor(toward: sunDirection)
        let moon = Atmosphere.transmittance(toward: moonDirection) * TimeOfDay.moonIntensity * timeOfDay.moonBrightness
                 * SIMD3(0.82, 0.9, 1.0)
        if simd_reduce_add(sun) > 0 || simd_reduce_add(moon) <= 0 {
            lightDirection = sunDirection.y > 0 ? sunDirection : SIMD3(sunDirection.x, 0.01, sunDirection.z)
            lightColor = sun
        } else {
            lightDirection = moonDirection
            lightColor = moon
        }
    }

    /// Mountain shadows follow the light: once it has moved more than ~0.2°, re-bake the shadow
    /// heights into the back copy, one slice of rows per frame, then swap it to the front.
    private func rebakeTerrainLighting(_ encoder: MTLComputeCommandEncoder) {
        if rebake == nil && simd_dot(lightDirection, bakedLightDirection) < cos(Float(0.2) * .pi / 180) {
            rebake = (lightDirection, 0)
        }
        guard var job = rebake else { return }
        let n = heightMap.width
        let rows = (n + Renderer.rebakeSlices - 1) / Renderer.rebakeSlices
        let first = job.slice * rows
        let count = min(rows, n - first)
        var sun = SIMD4<Float>(job.direction, TerrainConfig.metersPerCell)
        var params = SIMD4<UInt32>(UInt32(first), 0, 0, 0)   // these rows only, keep the existing AO
        encoder.setComputePipelineState(terrainLightingPipeline)
        encoder.setTexture(heightMap, index: 0)
        encoder.setTexture(terrainLightingTextures[1 - terrainLightingFront], index: 1)
        encoder.setTexture(terrainLightingTextures[terrainLightingFront], index: 2)
        encoder.setBytes(&sun, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setBytes(&params, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 1)
        encoder.dispatchThreads(MTLSize(width: n, height: count, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        job.slice += 1
        if job.slice >= Renderer.rebakeSlices {
            terrainLightingFront = 1 - terrainLightingFront
            bakedLightDirection = job.direction
            rebake = nil
        } else {
            rebake = job
        }
    }

    private func ensureDepth(width: Int, height: Int) -> MTLTexture? {
        if depthTarget?.width != width || depthTarget?.height != height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: depthFormat, width: width, height: height, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]   // later passes read the scene depth
            desc.storageMode = .private
            depthTarget = device.makeTexture(descriptor: desc)
        }
        return depthTarget
    }

    /// Fits one sun-view orthographic box per cascade around a slice of the camera's view.
    /// Each box is a bounding sphere of the slice (so its size doesn't change as the camera turns)
    /// and is snapped to whole shadow texels (so shadow edges don't shimmer as the camera moves).
    private func shadowCascades(aspect: Float) -> ShadowUniforms {
        let L = lightDirection
        let invView = camera.viewMatrix.inverse
        let forward = -simd_normalize(SIMD3(invView.columns.2.x, invView.columns.2.y, invView.columns.2.z))
        let eyePos = camera.position
        let tanHalf = tan(Float.pi / 6)
        let up: SIMD3<Float> = abs(L.y) > 0.99 ? [1, 0, 0] : [0, 1, 0]
        var matrices: [float4x4] = []
        var texels: [Float] = []
        var near: Float = 0.5
        for far in ShadowConfig.splits {
            let mid = (near + far) / 2
            let center = eyePos + forward * mid
            let halfH = tanHalf * far, halfW = halfH * aspect
            let i = matrices.count
            let radius = ceil(((far - mid) * (far - mid) + halfH * halfH + halfW * halfW).squareRoot() * ShadowConfig.margin[i])
            let view = float4x4.lookAt(eye: center + L * ShadowConfig.casterReach, target: center, up: up)
            var vp = float4x4.orthographic(radius: radius, near: 0, far: ShadowConfig.casterReach + radius) * view
            // Snap: move the projection so the world origin lands exactly on a texel.
            let res = Float(ShadowConfig.resolution)
            let origin = vp * SIMD4<Float>(0, 0, 0, 1)
            let texelCoord = SIMD2(origin.x, origin.y) * res / 2
            let offset = (SIMD2(texelCoord.x.rounded(), texelCoord.y.rounded()) - texelCoord) * 2 / res
            vp.columns.3.x += offset.x
            vp.columns.3.y += offset.y
            matrices.append(vp)
            texels.append(2 * radius / res)
            near = far
        }
        return ShadowUniforms(cascades: (matrices[0], matrices[1], matrices[2]),
                              splits: [ShadowConfig.splits[0], ShadowConfig.splits[1], ShadowConfig.splits[2], 0],
                              texel: [texels[0], texels[1], texels[2], 0])
    }

    /// The grade for this moment: warmer around sunrise and sunset, flatter, cooler and less
    /// saturated in storms, slightly cooler at night. Neutral when post effects are off.
    private func currentGrading(bloomLevels: Int) -> Grading {
        guard postEffects else {
            return Grading(whiteBalance: [1, 1, 1, 0], tone: [1, 1, 0, 0], shadowTint: [1, 1, 1, 0],
                           highlightTint: [1, 1, 1, Float(bloomLevels)])
        }
        let elevation = sunDirection.y
        let golden = min(max((0.3 - elevation) / 0.25, 0), 1) * min(max((elevation + 0.08) / 0.08, 0), 1)
        let storm = weather.overcast
        let night = timeOfDay.nightAmount
        let warmth = 0.10 * golden - 0.05 * night - 0.05 * storm
        let toneDown = 1 - 0.5 * storm
        return Grading(
            whiteBalance: [1 + warmth, 1, 1 - warmth * 1.2, 0],
            tone: [GradingConfig.contrast - 0.10 * storm, GradingConfig.saturation - 0.25 * storm + 0.05 * golden,
                   GradingConfig.vignette, GradingConfig.bloomStrength],
            shadowTint: SIMD4(simd_mix(SIMD3(repeating: 1), GradingConfig.shadowTint, SIMD3(repeating: toneDown)), 0),
            highlightTint: SIMD4(simd_mix(SIMD3(repeating: 1), GradingConfig.highlightTint, SIMD3(repeating: toneDown)),
                                 Float(bloomLevels)))
    }

    /// Bloom: shrink the image in steps, then rebuild it upwards adding each level back in.
    /// Leaves the result (the sum of all levels) in bloomMips[0].
    private func encodeBloom(_ commandBuffer: MTLCommandBuffer, source: MTLTexture) {
        // Start at a quarter of the screen size: the glow is soft anyway, and reading the full-size
        // image at half resolution was most of the cost.
        let w = source.width / 4, h = source.height / 4
        if bloomMips.first?.width != w || bloomMips.first?.height != h {
            bloomMips = []
            var mw = w, mh = h
            while bloomMips.count < GradingConfig.bloomLevels && mw >= 8 && mh >= 8 {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: hdrFormat, width: mw, height: mh, mipmapped: false)
                desc.usage = [.renderTarget, .shaderRead]
                desc.storageMode = .private
                guard let t = device.makeTexture(descriptor: desc) else { break }
                bloomMips.append(t)
                mw /= 2; mh /= 2
            }
        }
        func pass(target: MTLTexture, src: MTLTexture, pipeline: MTLRenderPipelineState, load: Bool, first: Bool) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target
            d.colorAttachments[0].loadAction = load ? .load : .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let enc = commandBuffer.renderEncoder(descriptor: d) else { return }
            var params = BloomParams(source: [first ? 1 : 0, 1, 1 / Float(src.width), 1 / Float(src.height)],
                                     target: [1 / Float(target.width), 1 / Float(target.height), 0, 0])
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(src, index: 0)
            enc.setFragmentBytes(&params, length: MemoryLayout<BloomParams>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        for (i, mip) in bloomMips.enumerated() {
            pass(target: mip, src: i == 0 ? source : bloomMips[i - 1], pipeline: bloomDownPipeline, load: false, first: i == 0)
        }
        for i in stride(from: bloomMips.count - 2, through: 0, by: -1) {
            pass(target: bloomMips[i], src: bloomMips[i + 1], pipeline: bloomUpPipeline, load: true, first: false)
        }
    }

    /// Moves exposure towards what last frame's average brightness calls for.
    private func updateExposure(dt: Float) {
        if let fixed = ProcessInfo.processInfo.environment["LEGGARA_EXPOSURE"].flatMap(Float.init) {
            exposure = fixed   // debugging aid: bypass auto-exposure
            return
        }
        let average = max(luminanceBuffer.contents().load(as: Float.self), 1e-4)
        let full = log(ExposureConfig.key / average)
        let target = exp(min(max(full * ExposureConfig.compensation, log(0.05)), log(50)))
        if adaptExposureInstantly {
            exposure = target
        } else {
            let rate = 1 - exp(-dt * ExposureConfig.adaptationRate)
            exposure = exp(log(exposure) + (log(target) - log(exposure)) * rate)
        }
    }

    /// Encodes a full frame into `color`. Everything up to step 6 is linear HDR:
    /// 0. sky view table and cloud shadow map, 1. sky + terrain (+ lightning) into the scene target,
    /// 2. water (copies the scene, shading water where it's in front) into the HDR target,
    /// 3. clouds and rain shafts ray-marched at reduced resolution, 4. clouds blended on top,
    /// 5. TAA (temporal anti-aliasing), 6. rain streaks, 7. average brightness for auto-exposure,
    /// 8. tone mapping to the screen.
    private func encodeFrame(_ commandBuffer: MTLCommandBuffer, color: MTLTexture) {
        let now = fixedClock ?? CACurrentMediaTime()
        let dt = min(Float(now - lastTime), 0.1)
        lastTime = now
        let time = Float(now - startTime)
        weather.update(now: now, dt: dt)
        updateExposure(dt: dt)
        timeOfDay.update(dt: dt)
        updateLights()

        // Everything up to TAA renders at the reduced internal resolution.
        let outputWidth = color.width, outputHeight = color.height
        let width = max(Int(Float(outputWidth) * renderScale), 1)
        let height = max(Int(Float(outputHeight) * renderScale), 1)
        guard let depth = ensureDepth(width: width, height: height) else { return }
        let projection = float4x4.perspective(fovYRadians: .pi / 3, aspect: Float(width) / Float(max(height, 1)),
                                              near: 0.5, far: 6000)
        let unjitteredViewProjection = projection * camera.viewMatrix
        // Shift the whole image by a sub-pixel amount that changes every frame; TAA averages the results.
        frameIndex += 1
        let j = frameIndex % TAAConfig.jitterFrames + 1
        let jitter = SIMD2<Float>(halton(j, 2) - 0.5, halton(j, 3) - 0.5)   // in render pixels
        var jittered = projection
        jittered.columns.2.x += jitter.x * 2 / Float(width)
        jittered.columns.2.y += jitter.y * 2 / Float(height)
        let viewProjection = jittered * camera.viewMatrix
        let cameraPosition = camera.position
        let flash = weather.flash
        let underwater = cameraPosition.y < TerrainConfig.waterLevel

        let cw = max(width / CloudConfig.resolutionDivisor, 1), ch = max(height / CloudConfig.resolutionDivisor, 1)
        var clouds = CloudUniforms(
            invViewProjection: viewProjection.inverse,
            cameraPosition: SIMD4(cameraPosition, 1),
            sunDirection: SIMD4(lightDirection, 0),
            layer: [CloudConfig.baseHeight, weather.cloudTop, weather.cloudCoverage, time],
            targetInfo: [Float(cw), Float(ch), Float(depth.width) / Float(cw), Float(depth.height) / Float(ch)],
            weather: [weather.rain, weather.cloudBrightness, weather.cloudExtinction, flash],
            flashPosition: SIMD4(weather.flashPosition, weather.hazeDensity),
            sunColor: SIMD4(lightColor, CloudConfig.shadowHalfExtent(light: lightDirection)),
            terrain: [TerrainConfig.sizeMeters / 2, TerrainConfig.metersPerCell, weather.shaftHaze, Float(frameIndex % 64)])

        let daylight = min(max((sunDirection.y + 0.1) / 0.2, 0), 1)   // how much the overcast glows: from the sun or the moon
        var sky = SkyUniforms(
            invViewProjection: viewProjection.inverse,
            cameraPosition: SIMD4(cameraPosition, 1),
            sunDirection: SIMD4(sunDirection, weather.sunDiskVisibility),
            sunColor: SIMD4(Atmosphere.sunColor(toward: sunDirection), 0),
            weather: [weather.overcast,
                      weather.overcastRadiance * (Atmosphere.sunIntensity * daylight
                                                  + TimeOfDay.moonIntensity * max(timeOfDay.moonBrightness, 0.05) * (1 - daylight)),
                      flash, Atmosphere.sunIntensity],
            moonDirection: SIMD4(moonDirection, TimeOfDay.moonIntensity * timeOfDay.moonBrightness),
            night: [timeOfDay.starVisibility * (1 - weather.overcast), timeOfDay.hours / 24 * 2 * .pi,
                    weather.sunDiskVisibility, time],
            moonPhase: [timeOfDay.moonIllumination, 0, 0, 0])

        var weatherUniforms = WeatherUniforms(
            viewProjection: viewProjection,
            cameraPosition: SIMD4(cameraPosition, time),
            rain: [weather.rain, RainConfig.boxHalfSize, CloudConfig.baseHeight, TerrainConfig.waterLevel],
            light: SIMD4(weather.rainLight * (0.03 + 0.97 * (1 - timeOfDay.nightAmount)), flash * 4))

        var vegetation = VegetationUniforms(
            viewProjection: viewProjection,
            cameraPosition: SIMD4(cameraPosition, time),
            sunDirection: SIMD4(lightDirection, TerrainConfig.waterLevel),
            sunColor: SIMD4(lightColor, weather.sunScale),
            terrain: [TerrainConfig.sizeMeters / 2, TerrainConfig.metersPerCell, CloudConfig.shadowHalfExtent(light: lightDirection), weather.ambientScale],
            wind: SIMD4(VegetationConfig.windDirection.x, VegetationConfig.windDirection.y, weather.windStrength, weather.hazeDensity))
        var maxBlades = UInt32(VegetationConfig.maxBlades)

        // Grass blade count starts at zero every frame; the placement pass counts them up.
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        if let grassMeshes {
            for t in grassMeshes.parts.indices { blit.fill(buffer: grassArgs[0], range: (t * 20 + 4)..<(t * 20 + 8), value: 0) }
        } else {
            for args in grassArgs { blit.fill(buffer: args, range: 4..<8, value: 0) }
        }
        blit.endEncoding()

        // 0. Sky view table (sky radiance in every direction), cloud shadow map, grass placement,
        //    and (when the light has moved) a slice of the mountain-shadow re-bake
        guard let computeEncoder = commandBuffer.computeEncoder() else { return }
        rebakeTerrainLighting(computeEncoder)
        computeEncoder.setComputePipelineState(skyViewPipeline)
        computeEncoder.setTexture(skyViewLUT, index: 0)
        computeEncoder.setTexture(transmittanceLUT, index: 1)
        computeEncoder.setBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        computeEncoder.dispatchThreads(MTLSize(width: skyViewLUT.width, height: skyViewLUT.height, depth: 1),
                                       threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        computeEncoder.setComputePipelineState(cloudShadowPipeline)
        computeEncoder.setTexture(cloudShadowMap, index: 0)
        computeEncoder.setTexture(cloudNoise, index: 1)
        computeEncoder.setBytes(&clouds, length: MemoryLayout<CloudUniforms>.stride, index: 0)
        computeEncoder.dispatchThreads(MTLSize(width: CloudConfig.shadowMapSize, height: CloudConfig.shadowMapSize, depth: 1),
                                       threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        if !underwater {
            computeEncoder.setComputePipelineState(grassGeneratePipeline)
            computeEncoder.setBytes(&vegetation, length: MemoryLayout<VegetationUniforms>.stride, index: 0)
            computeEncoder.setBytes(&maxBlades, length: 4, index: 4)
            computeEncoder.setTexture(heightMap, index: 0)
            computeEncoder.setTexture(cloudNoise, index: 1)
            if grassMeshes != nil {
                var capacity = UInt32(VegetationConfig.grassClumpCapacity)
                computeEncoder.setBytes(&capacity, length: 4, index: 4)
                computeEncoder.setBuffer(grassBlades[0], offset: 0, index: 2)
                computeEncoder.setBuffer(grassArgs[0], offset: 0, index: 3)
                let cellSize = VegetationConfig.grassClumpCell, radius = VegetationConfig.grassClumpRadius
                let cells = Int(ceil(2 * radius / cellSize))
                var params = SIMD4<Float>(cellSize, Float(cells), 0, radius)
                computeEncoder.setBytes(&params, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                computeEncoder.dispatchThreads(MTLSize(width: cells, height: cells, depth: 1),
                                               threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
            for (li, layer) in VegetationConfig.grassLayers.enumerated() where grassMeshes == nil {
                computeEncoder.setBuffer(grassBlades[li], offset: 0, index: 2)
                computeEncoder.setBuffer(grassArgs[li], offset: 0, index: 3)
                let cells = Int(ceil(2 * layer.outer / layer.cell))
                var params = SIMD4<Float>(layer.cell, Float(cells), layer.inner, layer.outer)
                computeEncoder.setBytes(&params, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                computeEncoder.dispatchThreads(MTLSize(width: cells, height: cells, depth: 1),
                                               threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        }
        computeEncoder.endEncoding()

        // 0b. Object shadow map: trees into every cascade, grass into the nearest one
        let fitted = shadowCascades(aspect: Float(width) / Float(max(height, 1)))
        let fittedMatrices = [fitted.cascades.0, fitted.cascades.1, fitted.cascades.2]
        var matrices = cascadeMatrices ?? fittedMatrices
        var redraw: [Int] = []
        for i in 0..<3 where cascadeMatrices == nil || frameIndex % ShadowConfig.updateInterval[i] == 0 {
            matrices[i] = fittedMatrices[i]
            cascadeTexels[i] = fitted.texel[i]
            redraw.append(i)
        }
        cascadeMatrices = matrices
        var shadows = ShadowUniforms(cascades: (matrices[0], matrices[1], matrices[2]), splits: fitted.splits,
                                     texel: [cascadeTexels[0], cascadeTexels[1], cascadeTexels[2], 0])

        // Tree culling: for the camera and each cascade, keep only the trees inside its view.
        let treeTypes = treeArgsZero.length / (20 * Renderer.treeViews)
        guard let resetBlit = commandBuffer.makeBlitCommandEncoder() else { return }
        resetBlit.copy(from: treeArgsZero, sourceOffset: 0, to: culledTreeArgs, destinationOffset: 0, size: treeArgsZero.length)
        resetBlit.endEncoding()
        guard let cullEncoder = commandBuffer.computeEncoder() else { return }
        var cullViews = [viewProjection, matrices[0], matrices[1], matrices[2]]
        var cullInfo = SIMD4<UInt32>(UInt32(treeCapacity), UInt32(treeTypes), UInt32(Renderer.treeViews), treeMeshes != nil ? 1 : 0)
        cullEncoder.setComputePipelineState(treeCullPipeline)
        cullEncoder.setBuffer(trees, offset: 0, index: 0)
        cullEncoder.setBuffer(culledTrees, offset: 0, index: 1)
        cullEncoder.setBuffer(culledTreeArgs, offset: 0, index: 2)
        cullEncoder.setBytes(&cullViews, length: MemoryLayout<float4x4>.stride * cullViews.count, index: 3)
        cullEncoder.setBytes(&cullInfo, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 4)
        cullEncoder.setBuffer(treeArgs, offset: 0, index: 5)
        cullEncoder.dispatchThreads(MTLSize(width: treeCapacity, height: treeTypes, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        cullEncoder.endEncoding()
        for i in redraw {
            let matrix = matrices[i]
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = shadowMap
            pass.depthAttachment.slice = i
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .store
            guard let enc = commandBuffer.renderEncoder(descriptor: pass) else { return }
            var sunView = vegetation
            sunView.viewProjection = matrix
            enc.setDepthStencilState(depthState)
            enc.setDepthBias(1, slopeScale: 2, clamp: 0.01)   // keeps surfaces from shadowing themselves
            enc.setRenderPipelineState(treeShadowPipeline)
            enc.setVertexBytes(&sunView, length: MemoryLayout<VegetationUniforms>.stride, index: 0)
            drawTrees(enc, view: i + 1)
            if i == 0 && !underwater {
                // Only the near grass layer: blade shadows can't be seen further away.
                enc.setRenderPipelineState(grassShadowPipeline)
                enc.setVertexTexture(cloudNoise, index: 0)
                if grassMeshes != nil {
                    drawGrassClumps(enc, textureIndex: 0)
                } else {
                    enc.setVertexBuffer(grassBlades[0], offset: 0, index: 1)
                    enc.setVertexBytes(&maxBlades, length: 4, index: 2)
                    enc.drawPrimitives(type: .triangleStrip, indirectBuffer: grassArgs[0], indirectBufferOffset: 0)
                }
            }
            enc.endEncoding()
        }

        // 1. Sky, then terrain, then the lightning bolt added on top (depth-tested, so hills hide it)
        guard let sceneColorTarget = ensureTexture(&sceneColorTarget, width: width, height: height, format: hdrFormat),
              let hdrTarget = ensureTexture(&hdrTarget, width: width, height: height, format: hdrFormat) else { return }
        let scenePass = MTLRenderPassDescriptor()
        scenePass.colorAttachments[0].texture = sceneColorTarget
        scenePass.colorAttachments[0].loadAction = .dontCare   // the sky covers every pixel
        scenePass.colorAttachments[0].storeAction = .store
        scenePass.depthAttachment.texture = depth
        scenePass.depthAttachment.loadAction = .clear
        scenePass.depthAttachment.clearDepth = 1
        scenePass.depthAttachment.storeAction = .store
        guard let sceneEncoder = commandBuffer.renderEncoder(descriptor: scenePass) else { return }

        sceneEncoder.setDepthStencilState(skyDepthState)
        sceneEncoder.setRenderPipelineState(skyPipeline)
        sceneEncoder.setFragmentBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        sceneEncoder.setFragmentTexture(skyViewLUT, index: 0)
        sceneEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        var terrain = TerrainUniforms(
            viewProjection: viewProjection,
            cameraPosition: SIMD4(cameraPosition, 1),
            lightDirection: SIMD4(lightDirection, 0),
            params: [Float(TerrainConfig.verticesPerSide), TerrainConfig.metersPerCell, TerrainConfig.waterLevel,
                     CloudConfig.shadowHalfExtent(light: lightDirection)],
            sunColor: SIMD4(lightColor, 1),
            weather: [weather.rain, weather.sunScale, weather.ambientScale, weather.hazeDensity],
            flash: SIMD4(weather.flashPosition, flash))
        sceneEncoder.setDepthStencilState(depthState)
        sceneEncoder.setRenderPipelineState(terrainPipeline)
        sceneEncoder.setVertexTexture(heightMap, index: 0)
        sceneEncoder.setVertexBytes(&terrain, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        sceneEncoder.setFragmentBytes(&terrain, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        sceneEncoder.setFragmentTexture(cloudShadowMap, index: 0)
        sceneEncoder.setFragmentTexture(skyViewLUT, index: 1)
        sceneEncoder.setFragmentTexture(terrainLighting, index: 2)
        sceneEncoder.setFragmentTexture(materialAlbedo, index: 3)
        sceneEncoder.setFragmentTexture(materialSurface, index: 4)
        sceneEncoder.setFragmentTexture(cloudNoise, index: 5)
        sceneEncoder.setFragmentTexture(shadowMap, index: 6)
        sceneEncoder.setFragmentBytes(&shadows, length: MemoryLayout<ShadowUniforms>.stride, index: 2)
        sceneEncoder.drawIndexedPrimitives(type: .triangle, indexCount: terrainIndexCount,
                                           indexType: .uint32, indexBuffer: terrainIndexBuffer, indexBufferOffset: 0)

        // Trees, then grass (one indirect draw each: the GPU decided how many instances).
        sceneEncoder.setRenderPipelineState(treePipeline)
        sceneEncoder.setVertexBytes(&vegetation, length: MemoryLayout<VegetationUniforms>.stride, index: 0)
        sceneEncoder.setFragmentBytes(&vegetation, length: MemoryLayout<VegetationUniforms>.stride, index: 0)
        sceneEncoder.setFragmentTexture(cloudShadowMap, index: 0)
        sceneEncoder.setFragmentTexture(skyViewLUT, index: 1)
        sceneEncoder.setFragmentTexture(terrainLighting, index: 2)
        sceneEncoder.setFragmentTexture(cloudNoise, index: 3)
        sceneEncoder.setFragmentTexture(shadowMap, index: 4)
        sceneEncoder.setFragmentBytes(&shadows, length: MemoryLayout<ShadowUniforms>.stride, index: 1)
        drawTrees(sceneEncoder, view: 0)
        if !underwater {
            sceneEncoder.setRenderPipelineState(grassPipeline)
            sceneEncoder.setVertexBytes(&maxBlades, length: 4, index: 2)
            sceneEncoder.setVertexTexture(cloudNoise, index: 0)
            if grassMeshes != nil { drawGrassClumps(sceneEncoder, textureIndex: 5) }
            for li in grassBlades.indices where grassMeshes == nil {
                sceneEncoder.setVertexBuffer(grassBlades[li], offset: 0, index: 1)
                sceneEncoder.drawPrimitives(type: .triangleStrip, indirectBuffer: grassArgs[li], indirectBufferOffset: 0)
            }
        }

        if weather.boltVisible {
            let bolt = weather.bolt
            sceneEncoder.setDepthStencilState(depthTestOnlyState)
            sceneEncoder.setRenderPipelineState(boltPipeline)
            sceneEncoder.setVertexBytes(&weatherUniforms, length: MemoryLayout<WeatherUniforms>.stride, index: 0)
            bolt.withUnsafeBytes { sceneEncoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 1) }
            sceneEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: bolt.count)
        }
        sceneEncoder.endEncoding()

        // 2. Water, written to the HDR target along with the rest of the scene
        var water = WaterUniforms(
            viewProjection: viewProjection,
            invViewProjection: viewProjection.inverse,
            cameraPosition: SIMD4(cameraPosition, time),
            sunDirection: SIMD4(lightDirection, TerrainConfig.waterLevel),
            sunColor: SIMD4(lightColor, weather.hazeDensity),
            weather: [weather.rain, weather.sunScale, weather.ambientScale, flash],
            params: [CloudConfig.shadowHalfExtent(light: lightDirection), TerrainConfig.sizeMeters / 2, weather.waveEnergy, TerrainConfig.metersPerCell])
        let waterPass = MTLRenderPassDescriptor()
        waterPass.colorAttachments[0].texture = hdrTarget
        waterPass.colorAttachments[0].loadAction = .dontCare
        waterPass.colorAttachments[0].storeAction = .store
        guard let waterEncoder = commandBuffer.renderEncoder(descriptor: waterPass) else { return }
        waterEncoder.setRenderPipelineState(waterPipeline)
        waterEncoder.setFragmentBytes(&water, length: MemoryLayout<WaterUniforms>.stride, index: 0)
        waterEncoder.setFragmentTexture(sceneColorTarget, index: 0)
        waterEncoder.setFragmentTexture(depth, index: 1)
        waterEncoder.setFragmentTexture(shoreDistance, index: 2)
        waterEncoder.setFragmentTexture(cloudNoise, index: 3)
        waterEncoder.setFragmentTexture(cloudShadowMap, index: 4)
        waterEncoder.setFragmentTexture(heightMap, index: 5)
        waterEncoder.setFragmentTexture(skyViewLUT, index: 6)
        waterEncoder.setFragmentTexture(terrainLighting, index: 7)
        waterEncoder.setFragmentTexture(shadowMap, index: 8)
        waterEncoder.setFragmentBytes(&shadows, length: MemoryLayout<ShadowUniforms>.stride, index: 1)
        waterEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        waterEncoder.endEncoding()

        // Under the water, the surface hides the sky: no clouds, rain shafts or rain streaks.
        if !underwater {
            // 3. Clouds and rain shafts into the low-res target
            guard let cloudTarget = ensureTexture(&cloudTarget, width: cw, height: ch, format: .rgba16Float) else { return }
            let cloudPass = MTLRenderPassDescriptor()
            cloudPass.colorAttachments[0].texture = cloudTarget
            cloudPass.colorAttachments[0].loadAction = .dontCare
            cloudPass.colorAttachments[0].storeAction = .store
            guard let cloudEncoder = commandBuffer.renderEncoder(descriptor: cloudPass) else { return }
            cloudEncoder.setRenderPipelineState(cloudPipeline)
            cloudEncoder.setFragmentBytes(&clouds, length: MemoryLayout<CloudUniforms>.stride, index: 0)
            cloudEncoder.setFragmentTexture(cloudNoise, index: 0)
            cloudEncoder.setFragmentTexture(depth, index: 1)
            cloudEncoder.setFragmentTexture(cloudShadowMap, index: 2)
            cloudEncoder.setFragmentTexture(skyViewLUT, index: 3)
            cloudEncoder.setFragmentTexture(terrainLighting, index: 4)
            cloudEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            cloudEncoder.endEncoding()

            // 4. Composite over the scene, then rain streaks near the camera
            let compPass = MTLRenderPassDescriptor()
            compPass.colorAttachments[0].texture = hdrTarget
            compPass.colorAttachments[0].loadAction = .load
            compPass.colorAttachments[0].storeAction = .store
            compPass.depthAttachment.texture = depth
            compPass.depthAttachment.loadAction = .load
            compPass.depthAttachment.storeAction = .dontCare
            guard let compEncoder = commandBuffer.renderEncoder(descriptor: compPass) else { return }
            compEncoder.setRenderPipelineState(compositePipeline)
            compEncoder.setFragmentTexture(cloudTarget, index: 0)
            compEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            compEncoder.endEncoding()
        }

        // 5. TAA: blend this frame into the full-resolution history (upscaling it); also write the display image
        let wasValid = historyTargets[0]?.width == outputWidth && historyTargets[0]?.height == outputHeight
        guard let historyRead = ensureTexture(&historyTargets[historyIndex], width: outputWidth, height: outputHeight, format: hdrFormat),
              let historyWrite = ensureTexture(&historyTargets[1 - historyIndex], width: outputWidth, height: outputHeight, format: hdrFormat),
              let displayTarget = ensureTexture(&displayTarget, width: outputWidth, height: outputHeight, format: hdrFormat) else { return }
        if !wasValid { historyValid = false }
        var taa = TAAUniforms(invViewProjection: viewProjection.inverse,
                              prevViewProjection: previousViewProjection,
                              params: [TAAConfig.newFrameWeight, historyValid ? 1 : 0, jitter.x, jitter.y])
        let taaPass = MTLRenderPassDescriptor()
        taaPass.colorAttachments[0].texture = historyWrite
        taaPass.colorAttachments[0].loadAction = .dontCare
        taaPass.colorAttachments[0].storeAction = .store
        taaPass.colorAttachments[1].texture = displayTarget
        taaPass.colorAttachments[1].loadAction = .dontCare
        taaPass.colorAttachments[1].storeAction = .store
        guard let taaEncoder = commandBuffer.renderEncoder(descriptor: taaPass) else { return }
        taaEncoder.setRenderPipelineState(taaPipeline)
        taaEncoder.setFragmentTexture(hdrTarget, index: 0)
        taaEncoder.setFragmentTexture(historyRead, index: 1)
        taaEncoder.setFragmentTexture(depth, index: 2)
        taaEncoder.setFragmentBytes(&taa, length: MemoryLayout<TAAUniforms>.stride, index: 0)
        taaEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        taaEncoder.endEncoding()
        historyIndex = 1 - historyIndex
        historyValid = true
        previousViewProjection = unjitteredViewProjection

        // 6. Rain streaks on top: they move too fast to blend over several frames
        let drops = Int(Float(RainConfig.maxDrops) * weather.rain)
        if !underwater && drops > 0 && cameraPosition.y - RainConfig.boxHalfSize < CloudConfig.baseHeight {
            let rainPass = MTLRenderPassDescriptor()
            rainPass.colorAttachments[0].texture = displayTarget
            rainPass.colorAttachments[0].loadAction = .load
            rainPass.colorAttachments[0].storeAction = .store
            guard let rainEncoder = commandBuffer.renderEncoder(descriptor: rainPass) else { return }
            rainEncoder.setRenderPipelineState(rainPipeline)
            rainEncoder.setVertexBytes(&weatherUniforms, length: MemoryLayout<WeatherUniforms>.stride, index: 0)
            rainEncoder.setFragmentBytes(&weatherUniforms, length: MemoryLayout<WeatherUniforms>.stride, index: 0)
            rainEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: drops)
            rainEncoder.endEncoding()
        }

        // 7. Average brightness for next frame's exposure
        guard let lumEncoder = commandBuffer.computeEncoder() else { return }
        lumEncoder.setComputePipelineState(luminancePipeline)
        lumEncoder.setTexture(displayTarget, index: 0)
        lumEncoder.setBuffer(luminanceBuffer, offset: 0, index: 0)
        lumEncoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        lumEncoder.endEncoding()

        // 8. Bloom from the final HDR image
        encodeBloom(commandBuffer, source: displayTarget)
        var grading = currentGrading(bloomLevels: bloomMips.count)

        // 9. Tone map to the screen (with light sharpening and color grading)
        var post = SIMD4<Float>(exposure, TAAConfig.sharpening, timeOfDay.nightAmount, 0)
        let postPass = MTLRenderPassDescriptor()
        postPass.colorAttachments[0].texture = color
        postPass.colorAttachments[0].loadAction = .dontCare
        postPass.colorAttachments[0].storeAction = .store
        guard let postEncoder = commandBuffer.renderEncoder(descriptor: postPass) else { return }
        postEncoder.setRenderPipelineState(tonemapPipeline)
        postEncoder.setFragmentTexture(displayTarget, index: 0)
        postEncoder.setFragmentTexture(bloomMips.first ?? displayTarget, index: 1)
        postEncoder.setFragmentBytes(&grading, length: MemoryLayout<Grading>.stride, index: 1)
        postEncoder.setFragmentBytes(&post, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        postEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        postEncoder.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        // All passes are built in encodeFrame; the view only supplies the drawable.
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        if dynamicResolution { adjustRenderScale() }
        encodeFrame(commandBuffer, color: drawable.texture)
        commandBuffer.addCompletedHandler { [weak self] cb in
            guard let self else { return }
            self.gpuTimeLock.lock()
            self.lastGPUTime = (cb.gpuEndTime - cb.gpuStartTime) * 1000
            self.gpuTimeLock.unlock()
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Renders offscreen and returns the image of the last of several frames.
    func snapshot(width: Int, height: Int) -> CGImage? {
        let colorDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        colorDesc.usage = .renderTarget
        colorDesc.storageMode = .shared
        guard let color = device.makeTexture(descriptor: colorDesc) else { return nil }

        // Render several frames and report the median, so the timing reflects a warmed-up GPU
        // rather than first-use costs or clock-speed changes.
        var times: [Double] = []
        // `LEGGARA_SNAPSHOT_SPIN=radians` turns the camera a little every frame (to check TAA ghosting).
        let spin = ProcessInfo.processInfo.environment["LEGGARA_SNAPSHOT_SPIN"].flatMap(Float.init) ?? 0
        let fixed = ProcessInfo.processInfo.environment["LEGGARA_FIXED_CLOCK"] == "1"
        if fixed { lastTime = startTime + 100; fixedClock = lastTime }
        for _ in 0..<16 {
            camera.yaw += spin
            if fixed { fixedClock! += 1.0 / 60.0 }
            guard let cmd = commandQueue.makeCommandBuffer() else { return nil }
            encodeFrame(cmd, color: color)
            cmd.commit()
            cmd.waitUntilCompleted()
            times.append(cmd.gpuEndTime - cmd.gpuStartTime)
        }
        let median = times.sorted()[times.count / 2]
        print(String(format: "GPU frame time: %.2f ms median of %d (%dx%d)", median * 1000, times.count, width, height))
        print(String(format: "Average luminance: %.6f, exposure: %.4f", luminanceBuffer.contents().load(as: Float.self), exposure))

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        color.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
