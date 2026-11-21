# Leggara Engine

A real-time landscape renderer in C++, with Metal (macOS) and Vulkan (Windows, Linux) backends.

![A sunset over a lake in Leggara Engine](images/time-sunset-lake.jpg)

Leggara Engine renders a 1 km² procedural landscape with volumetric clouds, dynamic weather,
volumetric water, grass and forests, and a full day–night cycle, all lit through a physically
based HDR pipeline.

## Features

- **Terrain:** GPU-generated heightmap with five procedural materials (grass, rock, sand, dirt, snow),
  mountain shadows and ambient occlusion
- **Sky:** physically based atmosphere, sun and moon on real orbital paths, moon phases, stars and the Milky Way
- **Clouds and weather:** ray-marched volumetric clouds, rain, lightning, thunder, light shafts
- **Water:** absorption, refraction, caustics, reflections, breaking shore waves, underwater view
- **Vegetation:** GPU-placed swaying grass and conifer forests with cascaded shadows
- **Image pipeline:** HDR, auto-exposure, temporal anti-aliasing and upscaling, dynamic resolution,
  bloom, color grading

See [PROGRESS.md](PROGRESS.md) for the full list, performance numbers, known limitations and the roadmap.

| Morning | Storm | Moonlit night |
|---|---|---|
| ![Morning](images/time-6.jpg) | ![Storm](images/weather-storm.jpg) | ![Night](images/night-full-moon.jpg) |

## Requirements

- **Windows or Linux:** a GPU with Vulkan 1.3, the [LunarG Vulkan SDK](https://vulkan.lunarg.com/)
  (it includes the Slang shader compiler), CMake 3.24+, Python 3, and a C++20 compiler
  (Visual Studio 2022 on Windows).
- **macOS:** Apple silicon, the Xcode command-line tools, CMake 3.24+, Python 3 and
  [Slang](https://github.com/shader-slang/slang) (or the Vulkan SDK, which also lets you run the
  Vulkan backend through MoltenVK).

The first CMake configure downloads the libraries it uses (SDL3, Dear ImGui, stb, cgltf,
vk-bootstrap, VMA; metal-cpp on macOS) at pinned versions.

## Build and run

Windows:

```powershell
cmake -S . -B build
cmake --build build --config Release
build\Release\LeggaraEngine.exe
```

macOS and Linux:

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
build/LeggaraEngine
```

On macOS the default is Metal; `--vulkan` uses the Vulkan backend instead.

## Controls

| Input | Action |
|---|---|
| Drag | Orbit the camera |
| Right-drag or Shift + drag | Pan |
| Scroll or pinch | Zoom |
| Double-click | Reset the camera |

The panel in the top-left corner sets the **weather** (clear → rain → thunderstorm), the **time of
day** (with an Animate option), the **moon phase**, and turns **bloom and grading** on or off.

## Snapshot mode

Renders offscreen, saves a PNG and prints the GPU frame time, without opening a window. Useful for
checking changes and comparing performance.

```bash
build/LeggaraEngine --snapshot out.png 2560x1600 --weather 0.5 --time 18.5
```

| Option | Meaning |
|---|---|
| `WIDTHxHEIGHT` | Image size (default 1280x800) |
| `--weather 0…1` | 0 clear, 0.5 rain, 1 thunderstorm |
| `--time 0…24` | Hour of the day |
| `--moon 0…1` | Moon phase: 0 new, 0.5 full |
| `--camera yaw,pitch,distance,targetY[,targetX,targetZ]` | Camera (radians and meters) |
| `--animate` | Run a 10-second day while rendering |
| `--no-post` | Turn off bloom and grading |
| `--vulkan` | Use the Vulkan backend (macOS; elsewhere it's the only one) |

## Project structure

```
cpp/app/        Window, control panel, camera input, snapshot mode
cpp/sim/        Camera, time of day, weather and lightning, atmosphere
cpp/assets/     Terrain textures and glTF trees and grass
cpp/renderer/   All GPU resources and the per-frame pass list
cpp/gpu/        Thin GPU layer, with Metal (cpp/gpu/metal) and Vulkan (cpp/gpu/vulkan) backends
Shaders/        Slang shaders: Terrain, Materials, Water, Clouds, Sky, Vegetation, Weather, Post
resources/      Terrain textures and models
legacy/         The original Swift + Metal version
```

[CLAUDE.md](CLAUDE.md) has a more detailed architecture overview and the project conventions.
