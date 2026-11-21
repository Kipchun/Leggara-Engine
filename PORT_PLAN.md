# Port plan: C++ with Metal-CPP (macOS) and Vulkan (Windows, Linux)

Branch: `CPP-Vulkan`. Goal: the same renderer, in C++, with two GPU backends: Metal through
metal-cpp on macOS, and Vulkan on Windows and Linux. The Swift version stays working on `main`
until the C++ version matches it.

## What there is to port

| Part | Size | Platform ties |
|---|---|---|
| `Renderer.swift` (all GPU work, pass list, resource setup) | 1,550 lines | Metal API throughout |
| Shaders: 8 `.metal` files, ~45 entry points | ~3,200 lines | Metal Shading Language, compiled from source at startup |
| Simulation: camera, time of day, weather, atmosphere, math | ~380 lines | `simd` |
| App: window, sliders, input, snapshot mode | ~270 lines | AppKit, MetalKit, ImageIO |
| Audio: synthesized rain and thunder | ~90 lines | AVFoundation |
| Asset loading: terrain textures, glTF trees and grass | ~380 lines | ImageIO, Foundation JSON |

The renderer uses only features both APIs have: compute-written indirect draws, buffer atomics,
2D arrays, 3D textures, depth array shadow maps with comparison sampling, two color targets (TAA),
depth bias, vertex pulling from buffers, and `rg11b10Float` HDR targets. Nothing needs to be
redesigned. The work is translation plus Vulkan's explicit synchronization.

## Decisions (recommended choice first)

1. **Shader language: Slang, one source for both backends.** Slang compiles to SPIR-V for Vulkan
   and to Metal Shading Language for Metal, and its syntax is close to HLSL. The 3,200 lines are
   rewritten once, not kept twice.
   - Generated MSL can still be compiled at runtime, the way the app works today, so the offline
     Metal compiler this machine lacks isn't needed.
   - Alternative: HLSL, with DXC producing SPIR-V and SPIRV-Cross producing MSL. This adds one
     more translation step on the Metal side.
2. **Window, input and audio: SDL3.**
   - Window and input: SDL3 makes the window on all three platforms, gives a Metal layer
     (`SDL_Metal_CreateView`) or a Vulkan surface, and handles mouse, trackpad and pinch input.
   - Audio: it also replaces AVAudioEngine for the synthesized rain and thunder.
   - Alternative: GLFW. It has no audio, and pinch input is weaker.
3. **Sliders and overlay: Dear ImGui.** It has SDL3, Metal and Vulkan backends, and replaces
   the AppKit sliders.
4. **Small libraries:**
   - stb_image and stb_image_write replace ImageIO.
   - cgltf replaces the hand-written glTF reader.
   - glm (or a ~200-line math header) replaces `simd`.
5. **Build: CMake**, with shader compilation as a build step. Vulkan setup uses
   vk-bootstrap and VMA (the Vulkan Memory Allocator).
6. **Vulkan level: 1.3.** That gives dynamic rendering and synchronization2, which avoids render
   pass objects and simplifies barriers. Every desktop GPU from the last several years supports it.

## Architecture

```
app/        SDL3 window, ImGui sliders, input → camera, snapshot mode, audio
sim/        camera, time of day, weather, atmosphere (ported from Swift as is)
assets/     terrain textures, glTF meshes (stb_image, cgltf)
renderer/   the pass list (today's encodeFrame), written once against the GPU layer below
gpu/        thin layer: buffers, textures, samplers, render/compute pipelines,
            command recording (render pass, compute, copy, mipmaps), indirect draws, timestamps
gpu/metal   metal-cpp backend
gpu/vulkan  Vulkan backend (barriers, descriptors, pipeline layouts)
shaders/    .slang sources → SPIR-V + MSL at build time
```

The GPU layer should be only as wide as the renderer needs, not a general engine API.

**How each Metal habit maps to Vulkan:**

| Metal (today) | Vulkan | Note |
|---|---|---|
| `setBytes` for small uniforms | push constants, or a per-frame ring buffer | ring buffer for anything over 128 bytes |
| Automatic hazard tracking | explicit barriers | the main new work (see Risks) |
| Indexed indirect arguments (5 words) | `VkDrawIndexedIndirectCommand` | same layout, so the compute shaders don't change |
| `[[instance_id]]` (excludes base instance) | `gl_InstanceIndex` (includes it) | the code always uses base instance 0 and buffer offsets, so no difference |
| `generateMipmaps` blit | chain of `vkCmdBlitImage` | a helper in the GPU layer |
| `gpuStartTime` / `gpuEndTime` | timestamp queries | needed for the snapshot frame time |
| Clip space y up | y down | flip with a negative-height viewport, so shaders stay the same |
| Uniform structs written twice (Swift + MSL) | one C++ header used by both C++ and Slang | ends the duplicate-struct rule in CLAUDE.md |

## Phases

Each phase ends with something that runs and can be checked against the Swift version with
snapshot mode, at the same views, comparing images and GPU time.

1. **Shaders to Slang, tested in the existing Swift app.** _Done (see "Phase 1 results" below)._ Convert the `.metal` files to Slang,
   generate MSL, and load that MSL in today's Swift renderer in place of the hand-written files.
   Shader bugs are then found in isolation, before any C++ exists. Done when snapshots match the
   current ones.
2. **C++ skeleton.** _Done (see "Phase 2 results" below)._
   - Build and window: CMake, SDL3 window, ImGui sliders.
   - Code: the simulation code ported, and the GPU layer with the metal-cpp backend.
   - Done when it clears the screen and draws the sky on macOS.
3. **Renderer on metal-cpp.** _Done (see "Phase 3 results" below)._ Port `Renderer.swift` pass by pass in the CLAUDE.md order: sky,
   terrain, trees and grass, water, clouds, TAA, post, then shadows and the re-bake. Metal first,
   because it is closest to the current code, so differences come from the port, not the API.
   Snapshot mode and GPU timing come along. Done when every standard view matches the Swift app
   and frame times are within noise.
4. **Vulkan backend.** _Done on this Mac through MoltenVK (see "Phase 4 results" below)._ Implement the GPU layer on Vulkan with validation layers on.
   - On this Mac it can already be run through MoltenVK, as a test only. That finds most bugs
     before a Windows or Linux machine is involved.
   - Done when it runs clean under validation and its snapshots match the Metal backend.
5. **Windows and Linux.** CI builds for both (GitHub Actions), and testing on real GPUs: at
   least one NVIDIA, AMD or Intel on Windows, and one on Linux. Done when both run and match.
6. **Retire the Swift version.** _Mostly done, ahead of phase 5 (see "Phase 6" below): the Swift
   app is in `legacy/`, docs and the `/snapshot` skill describe the C++ build; not merged into `main` yet._ Move the docs, `CLAUDE.md` and the `/snapshot` skill to the C++
   build, then merge into `main`.

## Risks

- **Vulkan synchronization.** Metal tracks resource hazards for us, and Vulkan doesn't. About 20
  passes read what earlier passes wrote: placement buffers, indirect arguments, the shadow
  map, the history targets. A missed barrier often works on one GPU and flickers on another. The
  fix is a small table of what each pass reads and writes, with barriers generated from it, and
  validation layers (with synchronization checks) on in every debug run.
- **Shader translation details.** MSL's `packed_float3`, fast-math defaults and some built-ins
  (`calculate_unclamped_lod`, `front_facing`, `dfdx`) need care. Phase 1 exists to catch these.
- **Uniform layout.** Vulkan's buffer layout rules differ from Metal's. Keeping the current
  float4 packing (already a project rule) avoids most surprises, as does compiling Slang with
  scalar layout.
- **Performance parity.** The Metal backend should match today. Vulkan through MoltenVK will be
  slower and is only for testing, not for judging performance.
- **Test hardware.** Only macOS is available here. Windows and Linux results depend on CI and on
  machines you have.

## Open questions for you

1. Slang (recommended) or HLSL for the shaders?
2. SDL3 (recommended) or GLFW?
3. Is there a Windows or Linux machine with a GPU for testing, and which GPUs matter?
4. Should the Swift version stay buildable on this branch until phase 6 (recommended, as the
   reference), or move to `main` only right away?

## Phase 1 results (19 Nov 2026)

All 8 shader files (44 entry points) are now Slang in `Shaders/`, compiled to the app's Metal by
`Scripts/build_shaders.py` (Slang 2026.21). Checked with a fixed snapshot clock against the last
Metal-only commit: the 11 deterministic standard views match to 0.03–0.38/255 on average (two
identical runs of the old build differ by under 0.01), the storm view checked by eye (its lightning
is random), the procedural tree/blade fallback within its own run-to-run noise. GPU time and startup
time unchanged (within ±1 ms and ~4.8 s both).

What phase 1 taught, for the next phases:

- **Bindings.** Slang honours `register(bN)`, `register(tN)` and `register(sN)` as Metal slots, but
  not the number of a writable texture's `register(uN)`: the build script sets those. Registers on
  entry-point parameters are ignored, so resources are file-level declarations. For Vulkan, each will
  also need a `[[vk::binding(N, set)]]`: today two entry points may share a slot under different
  names (Metal has a slot space per stage), which a Vulkan descriptor set doesn't allow.
- **Samplers.** Slang has no `constexpr sampler`, so the app now owns a 6-entry sampler table bound
  with every encoder (`ShaderSupport.swift`). The C++ GPU layer should do the same, which maps
  directly to a Vulkan descriptor set of immutable samplers.
- **Compile per entry point.** Compiling a whole file at once gives every entry point every resource
  in the file; one at a time gives each only what it uses.
- **Quirks found:** `SV_GroupThreadID` must be `uint3` (with `uint2` Slang computes `SV_GroupIndex`
  from a missing component); depth textures are read as `Texture2D<float>` and compared through
  `SampleCmpLevelZero`, which Slang turns into Metal depth textures.
- **Tooling added:** `LEGGARA_FIXED_CLOCK=1` makes snapshots repeatable, so later phases (metal-cpp,
  Vulkan) can be compared to the Swift app pixel by pixel.

## Phase 2 results (20 Nov 2026)

A C++20 / CMake build on macOS (`build/LeggaraEngine`) opens an SDL3 window and draws the
physically based sky with the Swift app's shaders, with ImGui sliders (weather, time of day + animate,
moon phase, bloom & grading), orbit / pan / zoom / double-click reset, and the same snapshot mode
(`--snapshot out.png [WxH] [--weather] [--time] [--moon] [--camera …] [--animate] [--no-post]`,
`LEGGARA_FIXED_CLOCK`, `LEGGARA_EXPOSURE`, `LEGGARA_SUN`, `LEGGARA_SNAPSHOT_SPIN`, median GPU time).

- **Layout:** `cpp/sim` (camera, time of day, weather, atmosphere, `Math.h`), `cpp/gpu/Gpu.h` (the GPU
  layer) with `cpp/gpu/metal` (metal-cpp backend, ImGui glue), `cpp/renderer` (`Renderer`,
  `Uniforms.h`), `cpp/app` (SDL3 window, ImGui panel, input, snapshot mode, audio stub).
- **Dependencies** (git-ignored, see CLAUDE.md): CMake 4.4.5, SDL3 3.4.20 (built static from
  source), Dear ImGui 1.93.0, metal-cpp 26.4, stb_image_write (nothings/stb 3f9200a). The math is a
  ~200-line header instead of glm.
- **Passes so far:** transmittance table (once), sky view table, sky into an `rg11b10Float` HDR
  target (with a depth buffer, ready for terrain), average luminance (auto-exposure works), tone
  mapping with sharpening and grading. Bloom is a 1×1 black texture. No TAA: the scene renders at the
  output resolution without jitter.

**Compared with the Swift app** (1280×800, `LEGGARA_FIXED_CLOCK=1`, fixed exposure, sky regions only;
differences in 0–255 sRGB steps):

| View | Region | `--no-post` mean / p99 | Notes |
|---|---|---|---|
| Straight up (`--weather 0 --camera 0.6,-1.4,40,200,0,0`) | > ~70° from the sun | 1.25 / 2 | |
| Sunset over the lake | clear gap between clouds | 1.0 / 2 | |
| Night sky (exposure 40) | above the tree line | 1.4 / 10 | p99 from star detail |
| Toward the sun | — | not comparable | clouds + light shafts cover the sky |

Sun disk, moon and star positions match. What remains, each checked:

- **About +1 step, mostly blue, C++ brighter.** `rg11b10Float` keeps 5 mantissa bits for blue, and
  each write rounds down slightly. The Swift image goes through more of these targets (water copy,
  cloud composite, 16 frames of TAA history, display target) than the C++ one. Rendering the C++ HDR
  target as RGBA16Float instead moved it the other way by the predicted amount (−0.6 blue).
  It should go away once those passes are ported.
- **Glow within ~70° of the sun** (up to 20 steps near the sun in the straight-up view): the cloud
  pass's light shafts (haze in-scattering, `Clouds.slang`), drawn even in clear weather. Comes with
  clouds in phase 3.
- **Star and Milky Way detail** (p99 ~10): the Swift app renders at 75% and TAA upscales it, so its
  stars are softer and slightly larger. The sun disk's thin dark rim is the tone mapping sharpen,
  visible in both.
- **With post effects on, ~6% darker** (about −2 to −3 steps): the bloom mix (`bloomStrength` 0.06)
  blends towards the black stand-in instead of the blurred image.

GPU time: ~0.5 ms at 1280×800, 1.4–3.3 ms at 2560×1600 (sky only; numbers vary with GPU clocks).
The window app runs at display refresh with flat memory use over 20 s.

Not checked here: the window's sliders and mouse/trackpad input. Screen capture isn't available,
so they need trying by hand. The app was only checked to start, run its frame loop and quit cleanly.

What phase 2 taught, for the next phases:

- **GPU layer shape.** Abstract classes (`gpu::Device`, `CommandBuffer`, `ComputeEncoder`,
  `RenderEncoder`, `Texture`, `Buffer`, pipelines, `Surface`/`Drawable`), with a factory per backend.
  Binding follows the shaders' Metal slots per stage (`setTexture(stage, slot, …)`, `setBytes`).
  Depth test/write are part of `RenderPipelineDesc` (as in Vulkan); Metal keeps a depth state next to
  the pipeline. Blending is per target with alpha always "keep destination", as every Swift pass uses.
  The sampler table is created by the device and bound by every encoder it hands out.
- **metal-cpp ownership.** `new…`/`alloc` results are released by the wrapper objects; everything
  else is autoreleased, so each frame runs inside a `gpu::FrameScope` (an autorelease pool; a
  no-op on Vulkan). Without it memory grows every frame.
- **ImGui's Metal backend** is Objective-C++ even with its metal-cpp interface
  (`IMGUI_IMPL_METAL_CPP`), and must be compiled **without** ARC in that mode. It lives behind
  `gpu/GpuImGui.h`, so the app stays free of Metal types; the Vulkan backend needs its own glue file.
- **SDL3 on macOS:** mouse deltas are in points even on Retina (the units the camera speeds were tuned
  in). Wheel deltas are already scaled so one factor (×0.1) matches the Swift app for trackpads and
  mice alike. `SDL_EVENT_PINCH_UPDATE`'s `scale` is 1 + NSEvent magnification.
- **Clock.** The fixed snapshot clock must start `lastTime` at the same point (100 s) as the Swift
  app, or the first frame's `dt` differs (it feeds weather, animation and exposure adaptation).
- **Uniforms.** `cpp/renderer/Uniforms.h` holds the structs with `static_assert`ed sizes. The Slang
  side still declares its own copy. Sharing one header with Slang (the plan's goal) still needs a
  small shim for `float4`/`float4x4`; worth doing as each pass's struct moves over in phase 3.
- **Comparisons.** zsh doesn't split an unquoted `$ARGS` into words, so a view's arguments in a
  variable reach the app as one string and are silently ignored (you get the default overview). Run
  comparison scripts with bash.

## Phase 3 results (20 Nov 2026)

`build/LeggaraEngine` now renders the whole scene: every pass of `Renderer.swift` is ported to
`cpp/renderer/Renderer.cpp` in the same order with the same slots and settings. That covers terrain
(heightmap, lighting bake and sliced re-bake, materials with the photographed textures), glTF trees
and grass with GPU placement and culling (and the procedural fallbacks), shadow cascades, water and
the shore distance field, clouds with light shafts and the composite, lightning and rain, TAA with
upscaling from 75%, auto-exposure, bloom, and grading. The window app has dynamic resolution.
New code in `cpp/assets` (`TerrainTextures`, `MeshAssets`: stb_image and cgltf v1.15).

**Compared with the Swift app** (1280×800, `LEGGARA_FIXED_CLOCK=1`, auto-exposure on in both).
Two runs of the Swift app differ by less than 0.01/255 except in the storm view:

| View | Mean | p99 | Pixels > 2/255 |
|---|---|---|---|
| Overview | 0.57 | 5 | 4.4% |
| Ground level | 0.60 | 3 | 1.9% |
| Shore close-up | 0.81 | 4 | 3.6% |
| Lake with trees | 0.40 | 2 | 0.7% |
| Meadow | 0.61 | 3 | 1.9% |
| Mountains from above | 0.73 | 4 | 4.6% |
| Toward the sun | 0.40 | 3 | 1.1% |
| Storm (vs the Swift run without a flash) | 0.36 | 2 | 0.5% |
| Sunset over the lake | 0.44 | 3 | 1.1% |
| Night sky | 0.12 | 1 | 0.3% |
| Underwater | 0.08 | 2 | 0.3% |

There is no color bias in any view (mean signed difference under 0.03), and auto-exposure lands
within 0.1% of the Swift value. `--animate` (sun moving, shadow re-bake) and `LEGGARA_SNAPSHOT_SPIN`
(TAA reprojection) match too (means 0.32 and 0.40). The storm view's lightning is random, so two
Swift runs differ by ~50/255 there; the C++ render matches the run that had no flash on the last frame.

What remains, each checked:

- **Faint outlines along edges** (silhouettes, cloud edges, the sun disk): TAA accumulates 16 jittered
  frames, so tiny float differences in the CPU-side matrices shift edges by fractions of a pixel. The
  matrix inverse is now computed in double precision, which cut these by about a third (ground:
  pixels over 2/255 from 4.9% to 1.9%). Evaluating matrix products in simd's fused order made no
  difference, so that change was reverted.
- **±1–3 noise on the photographed ground textures:** stb_image's JPEG decoder rounds slightly
  differently from Apple's ImageIO (measured on the texture files: mean 0.03–0.11, max 3).
  Expected, and the same on every platform from now on.

**GPU time at 2560×1600** (two alternating rounds, rests between runs): overview 18.2–18.8 ms
(Swift 19.3–19.6), rain 20.7–21.0 (20.1–21.1), storm 20.1–20.3 (20.3), shore close-up 21.9–22.2
(22.2–23.7). So performance matches. Both apps are over the 16.6 ms budget today on this machine;
that isn't something the port introduced.

Not checked: the procedural fallbacks (tree and grass shapes when the models are missing). Both apps
always find `resources/`, so those paths don't run; their pipelines are only built when needed.
The window was checked to start, run (dynamic resolution steps 0.75 → 0.60 under load) and quit
cleanly with steady memory; the sliders and camera were tried by hand after phase 2.

What phase 3 taught, for the next phases:

- **GPU layer additions:** 2D array and 3D textures with mipmaps; a `CopyEncoder` (fill, buffer and
  buffer-to-texture copies, mipmap generation); indexed, indirect and indexed-indirect draws;
  triangle strips; depth bias; render targets that are one slice of an array. Each maps directly to
  Vulkan (`vkCmdFillBuffer`, `vkCmdCopyBufferToImage`, a blit chain, `vkCmdDraw*Indirect`, …).
- **Barriers the Vulkan backend will need**, from the order in `encodeFrame`: grass args fill →
  grass placement → grass draws; tree args copy → cull → tree draws in the shadow and scene passes;
  re-bake → terrain lighting reads; cloud shadow compute → terrain, vegetation, water and cloud
  reads; scene color and depth → water; depth → clouds → composite; HDR → TAA → rain → luminance
  and bloom → tone mapping; TAA history ping-pong between frames. Metal tracks all of these today.
- **Uploads go through staging buffers and copies**, so all GPU textures can stay private (the
  Vulkan way); `Texture::write` is only for shared textures.
- **The glTF reader must keep the Swift reader's rules:** only a node's `matrix` counts (no TRS),
  first mesh in depth-first order, first primitive. cgltf would otherwise apply TRS too.
- **Mesh textures:** the Swift loader's premultiply / un-premultiply round trip (through
  CoreGraphics) is reproduced, so cut-out edges and the fill colors under them match.
- **Matrix precision matters for TAA comparisons**: keep the inverse in double precision.

## Phase 4 results (20 Nov 2026)

`cpp/gpu/vulkan` implements the GPU layer on Vulkan 1.3 (vk-bootstrap v1.4.363, VMA v3.5.0, the
LunarG SDK 1.4.363.1 in `.tools/VulkanSDK`). `--vulkan` (or `LEGGARA_GPU=vulkan`) selects it for the
window and for snapshots; Metal stays the default. On this Mac it runs through MoltenVK 1.4.2.

**How it fits the Metal-shaped renderer:**

- **Shaders:** `Scripts/build_shaders.py --spirv DIR` compiles each entry point to SPIR-V
  (scalar block layout, so structs pack like Metal's) and rewrites the Binding/DescriptorSet
  decorations: binding = stage base (vertex/compute 0, fragment 128) + kind base (buffers 0,
  textures 32, samplers 64) + Metal slot, all in set 0. `<Name>.layout` lists each entry point's
  resources and descriptor types. CMake runs it at build time into `build/shaders`; the Slang
  sources needed no changes, and the generated `.metal` files are unchanged.
- **Descriptors:** one push-descriptor set per pipeline (VK_KHR_push_descriptor), built from the
  layout files. The sampler table is immutable samplers. `setBytes` data goes into a per-frame
  upload buffer, recycled when the frame's fence signals.
- **Barriers:** every texture and buffer tracks its layout, last write and reads since. Compute
  and copy commands get their barriers right before them (Metal's in-order behavior). Render
  encoders record their commands and replay them in `end()`, after one batch of barriers for
  everything the pass touches. A resource bound for writing and reading in one dispatch goes
  to GENERAL.
- **Other mappings:** negative-height viewport (clip space as on Metal); front face clockwise
  (Metal's default; with the flipped viewport the window coordinates are the same); depth state
  in the pipeline; depth bias, viewport and topology as dynamic state; timestamp queries for the
  GPU time; resources destroyed while in flight are freed when their frame retires.

**Checked:**

- **Validation:** standard + synchronization validation on, 0 messages in all 11 standard views,
  `--animate`, `LEGGARA_SNAPSHOT_SPIN` and an 18-second window run (swap chain, ImGui, dynamic
  resolution). As a test of the test, removing all barriers produced layout errors and
  synchronization hazards, so the zero is meaningful.
- **Images, Vulkan vs Metal** (1280×800, fixed clock): overview 0.56, ground 0.77, shore 0.91,
  lake 0.53, meadow 0.68, mountains 0.85, toward the sun 0.56, storm 0.41, sunset 0.40, night 0.13,
  underwater 0.07 (mean difference /255, no color bias); `--animate` 0.45, spin 0.57.
- **GPU time at 2560×1600**, validation off: overview 19.9 ms (Metal 18.2), shore 22.8 (Metal 23.9).
  MoltenVK translates to Metal, so this says little about Vulkan on real drivers.

**Bugs found on the way** (fixed):

- **`SV_VertexID` excludes the base vertex on Vulkan** (Slang subtracts it, as Direct3D defines
  it), while Metal's vertex id includes it. Every glTF model after the first in a set read the
  wrong vertices. Fix: the merged index buffers now hold absolute indices and draws use base vertex
  0 (`MeshAssets.cpp`); the Metal image is unchanged. `SV_InstanceID` excludes the base instance
  on both, so instance data is unaffected.
- **Front-face winding**: counter-clockwise made two-sided grass and leaves dark (normals flipped
  on the wrong side). Clockwise, as on Metal.
- **Std430 layout** padded `MeshVertex` to 48 bytes: SPIR-V is now compiled with scalar layout.

**Not done / open:**

- **KosmicKrisp** (LunarG's other Vulkan-on-Metal driver, `LEGGARA_VULKAN_DRIVER=kosmickrisp`) runs
  with no validation messages but renders differently (streaked clouds, terrain shading; mean
  15.6/255 in the ground view). MoltenVK runs the same SPIR-V and calls and matches Metal, so this
  looks like a driver difference; worth checking again against a native driver in phase 5 before
  deciding.
- **Window resizing** on Vulkan (swap chain recreation) wasn't exercised: no input can be sent to
  the window here. The window sliders and camera on Vulkan weren't tried by hand either.
- **Windows and Linux** builds: the backend has no macOS-only code apart from the loader setup and
  the Metal backend being compiled on Apple. CMake still links the Metal frameworks
  unconditionally; that and SDL's Vulkan loader path need a small change in phase 5.

What phase 4 taught, for the next phases:

- **Two Slang system values differ from Metal on Vulkan:** `SV_VertexID` (base vertex excluded) and
  `SV_InstanceID` (base instance excluded, same as Metal). Keep base vertex 0 in every draw.
- **MoltenVK always has primitive restart on**; harmless with 32-bit indices below 0xFFFFFFFF. Its
  warning is noted once and not counted.
- **vk-bootstrap enables VK_KHR_swapchain when surface setup is deferred**, so headless runs
  (snapshots) must not defer it.
- **SDL checks the loader's surface extensions when loading it**, so on macOS the loader must be
  pointed at the SDK's drivers first (`gpu::configureVulkanLoader`).
- **vk-bootstrap v1.4.363 is five source files** (two more than its older releases), about 1.6 MB.

## Phase 6: the Swift version retired (20 Nov 2026)

Done before phase 5, so the C++ version can move to Windows (RTX 3060 Ti) as the main code.

- **Swift app → `legacy/`** (`Package.swift`, `Sources/`, with a frozen copy of the generated Metal
  shaders). It still builds and renders the same images (`swift build --package-path legacy`, run
  from the project root); CI now builds it from there. It is no longer developed.
- **Shaders are generated at build time** into `build/shaders/metal` and `build/shaders/spirv`
  (`build_shaders.py --metal/--spirv`); nothing generated is committed any more. The script reads and
  writes UTF-8 explicitly (Windows' default code page can't read the sources), and also finds the
  Vulkan SDK's `slangc`.
- **Dependencies are pinned in `CMakeLists.txt`** (URL + SHA-256) and downloaded on the first configure
  where `third_party/` doesn't have them. Tested offline here (the same archives through `file://`
  URLs, empty `third_party/`): every file passes its hash check, the build completes, and both
  backends render identically to the normal build.
- **Windows build changes, not compiled on Windows yet:** Metal, metal-cpp and Objective-C++ only on
  Apple; Vulkan the only backend elsewhere; MSVC flags (`/W3 /utf-8`, `NOMINMAX`); the macOS loader
  setup only on Apple. `cpp/tools/imgdiff` replaces the macOS-only comparison script.
- **Docs:** `CLAUDE.md`, `README.md`, `PROGRESS.md` and the `/snapshot` skill describe the C++ engine on
  both platforms.
- **Not done:** merging into `main` (after Windows works), a CI for the C++ build (phase 5).

**Phase 5 on Windows, what to look at first:**

1. Configure and build (`cmake -S . -B build`, `cmake --build build --config Release`). The first
   compile of MSVC-specific problems, if any, will show here.
2. `build\Release\LeggaraEngine.exe --snapshot out.png 1280x800 --weather 0.25` should end with
   `Vulkan validation messages: 0`. NVIDIA's driver is stricter than MoltenVK in places; any message
   is a real bug in the backend.
3. Compare the standard views with the Mac's renders (copy a few PNGs over): expect under ~1/255
   mean difference against the Metal backend, more only where GPUs round differently.
4. Window: resizing (swap chain recreation was never exercised on the Mac), sliders, camera.
5. GPU time at 2560×1600 with `LEGGARA_VALIDATION=0`: the first real-driver Vulkan numbers.
6. The Windows Vulkan SDK brings its own Slang; if its SPIR-V behaves differently, put the same
   Slang release as the Mac's (2026.21) in `.tools/` or set `SLANGC`.
