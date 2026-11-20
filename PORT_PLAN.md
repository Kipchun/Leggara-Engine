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
2. **C++ skeleton.**
   - Build and window: CMake, SDL3 window, ImGui sliders.
   - Code: the simulation code ported, and the GPU layer with the metal-cpp backend.
   - Done when it clears the screen and draws the sky on macOS.
3. **Renderer on metal-cpp.** Port `Renderer.swift` pass by pass in the CLAUDE.md order: sky,
   terrain, trees and grass, water, clouds, TAA, post, then shadows and the re-bake. Metal first,
   because it is closest to the current code, so differences come from the port, not the API.
   Snapshot mode and GPU timing come along. Done when every standard view matches the Swift app
   and frame times are within noise.
4. **Vulkan backend.** Implement the GPU layer on Vulkan with validation layers on.
   - On this Mac it can already be run through MoltenVK, as a test only. That finds most bugs
     before a Windows or Linux machine is involved.
   - Done when it runs clean under validation and its snapshots match the Metal backend.
5. **Windows and Linux.** CI builds for both (GitHub Actions), and testing on real GPUs: at
   least one NVIDIA, AMD or Intel on Windows, and one on Linux. Done when both run and match.
6. **Retire the Swift version.** Move the docs, `CLAUDE.md` and the `/snapshot` skill to the C++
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
