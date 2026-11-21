# Leggara Engine

A real-time landscape renderer in C++20 with two GPU backends: **Metal** (macOS, through metal-cpp)
and **Vulkan** 1.3 (Windows and Linux; on macOS through MoltenVK, for testing). 1024×1024 m
procedural terrain with lakes, volumetric clouds, weather, vegetation, time of day and a physically
based HDR pipeline. SDL3 window and input, Dear ImGui panel, shaders in Slang.

The original Swift + Metal app is in `legacy/`: the reference the C++ version was checked against,
no longer developed (`legacy/README.md`). How the port went, and what each phase found:
`PORT_PLAN.md`.

## Build and run

The first configure downloads the libraries (SDL3, Dear ImGui, stb, cgltf, vk-bootstrap, VMA;
metal-cpp on macOS) at pinned versions and checks their SHA-256 (`CMakeLists.txt`); copies already
in `third_party/` are used instead. The build compiles `Shaders/*.slang` into `build/shaders`.

**Windows** (Visual Studio 2022 with C++, CMake 3.24+, Python 3, Git, and the LunarG Vulkan SDK,
which brings Slang and the validation layers):

```powershell
cmake -S . -B build
cmake --build build --config Release
build\Release\LeggaraEngine.exe
```

**macOS** (Xcode command-line tools, Python 3; CMake 4.4.5 and Slang are in the git-ignored
`.tools/` on this machine, plus the Vulkan SDK in `.tools/VulkanSDK/1.4.363.1` for `--vulkan`):

```bash
CMAKE=.tools/cmake-4.4.5-macos-universal/CMake.app/Contents/bin/cmake
$CMAKE -S . -B build -DCMAKE_BUILD_TYPE=Release   # once (SDL3 builds with it, ~1 min)
$CMAKE --build build -j
build/LeggaraEngine            # Metal
build/LeggaraEngine --vulkan   # Vulkan through MoltenVK
```

**Linux**: as on Windows, with the Vulkan SDK (or distribution packages) and `-DCMAKE_BUILD_TYPE=Release`.
Not tried yet.

- Visual Studio puts the program in `build\Release\`; Make and Ninja builds in `build/`. Run it from
  the project folder or anywhere: it finds `resources/` in the working directory or the project.
- Backends: Metal is the default on macOS; elsewhere Vulkan is the only one. `--vulkan` or
  `LEGGARA_GPU=vulkan` picks Vulkan on macOS.
- **Vulkan validation** (including synchronization checks) is on by default and prints problems to
  the console as they happen; snapshots end by printing the number of messages, which must be 0.
  `LEGGARA_VALIDATION=0` turns it off (for timing). On macOS, `LEGGARA_VULKAN_DRIVER=kosmickrisp`
  uses LunarG's other driver instead of MoltenVK (it renders differently, see `PORT_PLAN.md`).
- `LEGGARA_SHADER_DIR` loads shaders from another folder.

## Shaders: Slang sources, generated Metal and SPIR-V

Shaders are written in **Slang** in `Shaders/*.slang`. The build runs `Scripts/build_shaders.py`
(`--metal DIR` and `--spirv DIR`); nothing generated is committed. A new `.slang` file is picked up
when CMake configures again.

- Slang: `$SLANGC`, else `.tools/slang-*/`, else the Vulkan SDK's, else `slangc` on PATH. The
  Windows Vulkan SDK's Slang may be a slightly different version from macOS's (2026.21 there).
- Each entry point is compiled on its own. Metal: merged into one `.metal` per file, each in a
  namespace named after the entry point, compiled from source when the app starts (the offline
  Metal compiler isn't needed). SPIR-V: one `.spv` per entry point plus `<Name>.layout`, the list of
  its resources and bindings.
- **Registers are the Metal slots** the renderer binds: `b`/`t`/`u` buffers → `[[buffer(N)]]`,
  `t` (read) and `u` (writable) textures → `[[texture(N)]]`. Resources are file-level declarations;
  two entry points may share a slot under different names (Metal slots are per stage), but one name
  must keep one slot. The script checks every slot against the declarations.
- **Vulkan bindings come from the Metal slots**: binding = stage base (vertex/compute 0, fragment
  128) + kind base (buffers 0, textures 32, samplers 64) + slot, all in descriptor set 0; the script
  writes them into the SPIR-V, so the sources need no Vulkan annotations. Buffers use scalar layout,
  so structs pack the same in C++, Metal and Vulkan.
- No `constexpr` samplers: every shader uses the shared **sampler table** declared in
  `Shaders/_Common.slang` (s0–s5). The GPU layer creates it and binds it with every encoder (Vulkan:
  immutable samplers).
- Translation rules that matter: matrices multiply with `mul(M, v)` (the C++ column-major data works
  as is); a matrix written column by column in MSL style is applied as `mul(v, M)`. Textures without
  mipmaps are read with `SampleLevel(…, 0)`; only the mipmapped ones (terrain materials, tree and
  grass textures) use `Sample`. Declare `SV_GroupThreadID` as `uint3` (with `uint2` Slang computes
  `SV_GroupIndex` wrong). Every draw uses **base vertex 0**: on Vulkan `SV_VertexID` excludes it, on
  Metal it doesn't. Compute shaders dispatched over a grid must check their bounds (Vulkan runs
  whole thread groups).
- A shader error that gets past Slang shows up as `Pipeline creation failed: …` when the app starts.

## Checking changes visually: snapshot mode

Screen capture isn't permitted on the Mac this was developed on, so rendering is checked with
offscreen snapshots (`build\Release\LeggaraEngine.exe` on Windows):

```bash
build/LeggaraEngine --snapshot out.png [WIDTHxHEIGHT] [--weather 0.5] [--time 18.5] [--moon 0.25]
    [--camera yaw,pitch,distance,targetY[,targetX,targetZ]] [--animate] [--no-post] [--vulkan]
```

- Renders 16 frames, saves the last, prints the **median GPU frame time** and exposure.
- Camera: yaw/pitch in radians (negative pitch looks up), distance and target in meters. With
  negative pitch the camera is *below* the target: keep targetY high enough or it ends up underground.
- Env vars: `LEGGARA_SUN=x,y,z` pins the light, `LEGGARA_EXPOSURE=1` fixes exposure,
  `LEGGARA_SNAPSHOT_SPIN=0.01` turns the camera between frames (TAA ghosting check),
  `LEGGARA_FIXED_CLOCK=1` runs the frames on a fixed clock, so identical runs give (nearly) identical
  images: use it to compare before/after renders pixel by pixel. Lightning (storm) and the procedural
  grass/tree fallback stay random.
- `build/imgdiff a.png b.png [x0,y0,x1,y1] [diff.png]` compares two renders (mean, median, 99th
  percentile and largest difference in 0–255 steps, color shift, share of pixels off by more than 2).
  Two identical runs differ by under 0.01 on average; Metal and Vulkan by under 1.
- In bash, keep a view's arguments in an array or unquoted under bash, not zsh: zsh doesn't split
  an unquoted `$ARGS` and the app then silently renders the default view.
- Use the `/snapshot` skill for the standard views and the review routine.

## Performance budget

Target: **under 16.6 ms GPU at 2560×1600** at the fixed 75% render scale snapshots use. On the Apple
A18 Pro Mac the heaviest views take 18–24 ms (the Swift app the same); the Windows GPU (RTX 3060 Ti)
hasn't been measured yet. Timings vary ±1 ms between identical runs and drift up when the GPU is
warm: compare medians, re-run suspicious numbers, and let the GPU rest ~20 s before important
measurements. Turn Vulkan validation off for timing. When something is slow, measure by temporarily
skipping passes rather than guessing. In the app, dynamic resolution (60–85%) absorbs overruns.

## Architecture

```
cpp/app/        SDL3 window, ImGui panel, camera input, snapshot mode, audio (stub)
cpp/sim/        camera, time of day, weather and lightning, atmosphere, Math.h
cpp/assets/     terrain textures (stb_image), glTF trees and grass (cgltf)
cpp/renderer/   Renderer (the pass list), Uniforms.h (structs shared with the shaders)
cpp/gpu/        Gpu.h: the thin GPU layer (buffers, textures, pipelines, encoders, surfaces)
cpp/gpu/metal   metal-cpp backend      cpp/gpu/vulkan   Vulkan backend
cpp/tools/      imgdiff
Shaders/        Slang sources          Scripts/         build_shaders.py
resources/      terrain textures and glTF models
legacy/         the original Swift app (reference only)
```

`Renderer::encodeFrame` (`cpp/renderer/Renderer.cpp`) is the per-frame pass list:

1. Compute: sky view table, cloud shadow map, grass placement, sliced mountain-shadow re-bake
2. Tree culling; object shadow cascades (trees + near grass) from the light's view
3. Scene (HDR, internal resolution): sky → terrain → trees → grass → lightning
4. Water (full-screen; refraction, reflections, underwater)
5. Clouds + rain shafts + light shafts (half internal resolution) → composite
6. TAA (temporal upscaling to screen resolution) → rain streaks
7. Auto-exposure → bloom → tone map + color grading to the output

| File | Contents |
|---|---|
| `Terrain.slang` | heightmap generation, terrain lighting bake (shadow height + AO), materials, shading |
| `Materials.slang` | procedural material texture generation (grass, rock, sand, dirt, snow) |
| `Water.slang` | shore distance field, waves, water shading, underwater |
| `Clouds.slang` | cloud noise bake, ray marching, cloud shadow map, rain/light shafts |
| `Sky.slang` | atmosphere LUTs, sun, moon phases, stars, Milky Way |
| `Vegetation.slang` | grass and tree placement and culling, geometry and shading |
| `Weather.slang` | rain streaks, lightning bolts |
| `Post.slang` | TAA, auto-exposure, bloom, color grading, tone mapping |
| `sim/Weather.*` / `sim/TimeOfDay.*` | weather curves, lightning sim / sun, moon, clock |
| `assets/TerrainTextures.*` | the photographed terrain textures from `resources/textures/landscape` (procedural fallback) |
| `assets/MeshAssets.*` | the glTF tree models (`resources/mesh/trees/tree`) and grass clumps (`resources/mesh/grass`); procedural trees/blades are the fallback |

**The GPU layer** follows Metal's binding model: resources are bound by slot per stage on
encoders (`setTexture(stage, slot, …)`, `setBytes` for small uniforms), and hazards are handled
by the backend. The Vulkan backend tracks every resource's state and inserts barriers itself, and
records each render pass to replay it after its barriers. Keep Metal types inside `cpp/gpu/metal` and
Vulkan types inside `cpp/gpu/vulkan`; the ImGui glue lives with each backend (`gpu/GpuImGui.h`).
Each frame's GPU work runs inside a `gpu::FrameScope` (an autorelease pool on Apple platforms).

## Conventions

- **Uniform structs exist twice**: C++ in `cpp/renderer/Uniforms.h` (sizes checked with
  `static_assert`), Slang in the shader. Keep field order and types identical; only `float4` /
  `float4x4` fields, to avoid alignment surprises.
- Some helpers are deliberately duplicated across shader files (each was compiled as its own library;
  with Slang they could move into a shared include, not done yet):
  `sampleSky`, `srgbToLinear`, `objectShadow`, `terrainSunVisibility`, and **`forestDensity`**
  (Vegetation.slang places trees, Terrain.slang darkens the floor — keep them identical).
- Lighting is linear HDR; artist colors are written in sRGB and converted with `srgbToLinear`.
- Tunables live in the `*Config` namespaces at the top of `cpp/renderer/Renderer.h` and in the
  `sim/Weather.h` curves.
- Comments explain *why* in plain language; keep that style.
- Preview images worth showing go in `images/`; scratch renders go in the session scratchpad.
- A change that should look the same (a refactor, a port) is checked with `LEGGARA_FIXED_CLOCK=1`
  renders and `imgdiff`, on both backends where available.
