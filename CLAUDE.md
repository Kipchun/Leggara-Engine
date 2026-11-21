# Leggara Engine

A real-time landscape renderer for macOS, written in Swift + Metal as a Swift package (no Xcode project).
1024×1024 m procedural terrain with lakes, volumetric clouds, weather, vegetation, time of day and a
physically based HDR pipeline.

It is being ported to C++ (metal-cpp on macOS, Vulkan later) on the `CPP-Vulkan` branch: see
`PORT_PLAN.md`. The Swift app stays the reference until the C++ one matches it.

## Build and run

```bash
swift build                      # debug build
swift run                        # opens the window
swift build -c release && .build/release/LeggaraEngine   # faster CPU side
```

## C++ version (port in progress)

```bash
CMAKE=.tools/cmake-4.4.5-macos-universal/CMake.app/Contents/bin/cmake
$CMAKE -S . -B build -DCMAKE_BUILD_TYPE=Release   # once (SDL3 builds with it, ~1 min)
$CMAKE --build build -j
build/LeggaraEngine                                # window
build/LeggaraEngine --snapshot out.png 1280x800 --weather 0.3 --time 15   # same arguments as Swift
```

- Sources in `cpp/`: `sim` (camera, time of day, weather, atmosphere, `Math.h`), `gpu/Gpu.h` (the thin
  GPU layer) with `gpu/metal` (the only place Metal types may appear), `assets` (terrain textures,
  glTF models), `renderer` (`Renderer`, the shared uniform structs in `Uniforms.h`), `app` (SDL3
  window, ImGui panel, input, snapshot mode).
- It renders the whole scene, matching the Swift app (see "Phase 3 results" in `PORT_PLAN.md`), and
  `cpp/assets` loads the terrain textures and glTF models (stb_image, cgltf) from `resources/`
  (working directory first, then the project folder). It loads the same generated
  `Sources/LeggaraEngine/*.metal` at startup (`LEGGARA_SHADER_DIR` overrides the folder) and
  honours the same env vars.
- Dependencies live in git-ignored folders: CMake 4.4.5 in `.tools/`; in `third_party/`: SDL3 3.4.20
  (source, built static), Dear ImGui 1.93.0, metal-cpp 26.4, `stb/stb_image.h` and
  `stb/stb_image_write.h` (nothings/stb commit 3f9200a) and `cgltf/cgltf.h` (v1.15). The archives
  are kept in `third_party/_dl/`. `CMakeLists.txt` names the folders, so a version change means
  changing it there.
- Renderer changes now go into both `Renderer.swift` and `cpp/renderer/Renderer.cpp` (plus
  `cpp/renderer/Uniforms.h` for uniform structs) until the Swift app is retired.
- **Vulkan backend** (`cpp/gpu/vulkan`): add `--vulkan` (or `LEGGARA_GPU=vulkan`) to any command,
  window or snapshot. Snapshots print the number of validation messages, which should be 0.
  - Validation (with synchronization checks) is on by default; `LEGGARA_VALIDATION=0` turns it off
    (for timing). `LEGGARA_VULKAN_DRIVER=kosmickrisp` uses LunarG's other driver instead of
    MoltenVK (it renders differently, see `PORT_PLAN.md`).
  - Needs the LunarG Vulkan SDK in `.tools/VulkanSDK/1.4.363.1` (installed headless, git-ignored),
    or `VULKAN_SDK` set; plus `third_party/vk-bootstrap` (v1.4.363) and `third_party/vma` (v3.5.0).
    Without an SDK the build has the Metal backend only.
  - The build compiles the Slang shaders to SPIR-V into `build/shaders` (`build_shaders.py --spirv`);
    bindings come from the Metal slots, so shaders need no Vulkan annotations. See the script's
    docstring for the binding numbers.
  - Every draw uses base vertex 0: on Vulkan the shaders' `SV_VertexID` excludes it, on Metal it
    doesn't.
- Every frame's GPU work runs inside a `gpu::FrameScope` (an autorelease pool for metal-cpp).
- To compare with the Swift app, render the same view with both under `LEGGARA_FIXED_CLOCK=1` and a
  fixed `LEGGARA_EXPOSURE`, using bash (zsh doesn't word-split an unquoted `$ARGS`). Known
  differences are listed under "Phase 3 results" in `PORT_PLAN.md`.

## Shaders: Slang sources, generated Metal

Shaders are written in **Slang** in `Shaders/*.slang` (so the same sources can later target Vulkan).
`Sources/LeggaraEngine/*.metal` are **generated: don't edit them**. After changing a `.slang` file:

```bash
python3 Scripts/build_shaders.py [Name ...]   # then swift build
```

- The script compiles each entry point on its own and merges them into one `.metal` per file, each in
  a namespace named after the entry point (`MTLLibrary.entryPoint(_:)` finds both forms). The
  generated files are committed, so `swift build` works without Slang. With `--spirv DIR` it writes
  SPIR-V for the C++ Vulkan backend instead (the CMake build does that by itself).
- Slang lives in `.tools/slang-*/` (git-ignored; release from github.com/shader-slang/slang), or set
  `SLANGC`.
- **Registers are the Metal slots** the renderer binds: `b`/`t`/`u` buffers → `[[buffer(N)]]`,
  `t` (read) and `u` (writable) textures → `[[texture(N)]]`. Resources are file-level declarations;
  two entry points may share a slot under different names (Metal slots are per stage), but one name
  must keep one slot. The script checks every slot against the declarations.
- No `constexpr` samplers: every shader uses the shared **sampler table** declared in
  `Shaders/_Common.slang` (s0–s5), which `SamplerTable` (`ShaderSupport.swift`) binds with every
  encoder. Create encoders with `computeEncoder()` / `renderEncoder(descriptor:)` so it's bound.
- Translation rules that matter: matrices multiply with `mul(M, v)` (Swift's column-major data works
  as is); a matrix written column by column in MSL style is applied as `mul(v, M)`. Textures without
  mipmaps are read with `SampleLevel(…, 0)`; only the mipmapped ones (terrain materials, tree and
  grass textures) use `Sample`. Declare `SV_GroupThreadID` as `uint3` (with `uint2` Slang computes
  `SV_GroupIndex` wrong).

The offline Metal compiler isn't installed on this machine: the generated `.metal` files are
**compiled from source at runtime** (`Renderer.makeLibrary`). A shader error that gets past Slang
shows up as `Pipeline creation failed: …` when the app starts. Every new shader file must be added to
`resources:` in `Package.swift`.

## Checking changes visually: snapshot mode

Screen capture isn't permitted here, so verify rendering with offscreen snapshots:

```bash
.build/debug/LeggaraEngine --snapshot out.png [WIDTHxHEIGHT] [--weather 0.5] [--time 18.5] [--moon 0.25]
    [--camera yaw,pitch,distance,targetY[,targetX,targetZ]] [--animate] [--no-post]
```

- Renders 16 frames, saves the last, prints the **median GPU frame time** and exposure.
- Camera: yaw/pitch in radians (negative pitch looks up), distance and target in meters. With
  negative pitch the camera is *below* the target: keep targetY high enough or it ends up underground.
- Env vars: `LEGGARA_SUN=x,y,z` pins the light, `LEGGARA_EXPOSURE=1` fixes exposure,
  `LEGGARA_SNAPSHOT_SPIN=0.01` turns the camera between frames (TAA ghosting check),
  `LEGGARA_FIXED_CLOCK=1` runs the frames on a fixed clock, so identical runs give (nearly) identical
  images: use it to compare before/after renders pixel by pixel. Lightning (storm) and the procedural
  grass/tree fallback stay random.
- Use the `/snapshot` skill for the standard views and the review routine.

## Performance budget

Target: **under 16.6 ms GPU at 2560×1600** (Retina) at the fixed 75% render scale snapshots use.
Timings on this machine vary ±1 ms between identical runs and drift up when the GPU is warm: compare
medians, re-run suspicious numbers, and let the GPU rest ~20 s before important measurements. When
something is slow, measure by temporarily skipping passes rather than guessing. In the app, dynamic
resolution (60–85%) absorbs overruns.

## Architecture

`Renderer.swift` owns everything GPU-side; `encodeFrame` is the per-frame pass list:

1. Compute: sky view table, cloud shadow map, grass placement, sliced mountain-shadow re-bake
2. Object shadow cascades (trees + near grass) from the light's view
3. Scene (HDR, internal resolution): sky → terrain → trees → grass → lightning
4. Water (full-screen; refraction, reflections, underwater)
5. Clouds + rain shafts + light shafts (half internal resolution) → composite
6. TAA (temporal upscaling to screen resolution) → rain streaks
7. Auto-exposure → bloom → tone map + color grading to the drawable

| File | Contents |
|---|---|
| `Terrain.slang` | heightmap generation, terrain lighting bake (shadow height + AO), materials, shading |
| `Materials.slang` | procedural material texture generation (grass, rock, sand, dirt, snow) |
| `Water.slang` | shore distance field, waves, water shading, underwater |
| `Clouds.slang` | cloud noise bake, ray marching, cloud shadow map, rain/light shafts |
| `Sky.slang` | atmosphere LUTs, sun, moon phases, stars, Milky Way |
| `Vegetation.slang` | grass and tree placement, geometry and shading |
| `Weather.slang` | rain streaks, lightning bolts |
| `Post.slang` | TAA, auto-exposure, bloom, color grading, tone mapping |
| `Weather.swift` / `TimeOfDay.swift` | weather curves, lightning sim / sun, moon, clock |
| `TerrainTextures.swift` | loads the photographed terrain textures from `resources/textures/landscape` (procedural fallback) |
| `MeshAssets.swift` | loads the glTF tree models (`resources/mesh/trees/tree`) and grass clumps (`resources/mesh/grass`); procedural trees/blades are the fallback |

## Conventions

- **Uniform structs exist twice** (Swift in `Renderer.swift`, Slang in the shader). Keep field order
  and types identical; use `SIMD4<Float>`/`float4` packing to avoid alignment surprises.
- Some helpers are deliberately duplicated across shader files (each was compiled as its own library;
  with Slang they could move into a shared include, not done yet):
  `sampleSky`, `srgbToLinear`, `objectShadow`, `terrainSunVisibility`, and **`forestDensity`**
  (Vegetation.slang places trees, Terrain.slang darkens the floor — keep them identical).
- Lighting is linear HDR; artist colors are written in sRGB and converted with `srgbToLinear`.
- Tunables live in `*Config` enums at the top of `Renderer.swift` and in `Weather.swift` curves.
- Comments explain *why* in plain language; keep that style.
- Preview PNGs in the project root are deliverables shown to the user; scratch renders go in the
  session scratchpad.
