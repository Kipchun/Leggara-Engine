# Leggara Engine

A real-time landscape renderer for macOS, written in Swift and Metal.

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

- macOS 13 or later
- A Mac with Apple silicon (developed and tuned on Apple GPUs)
- Swift 5.9 or later (Xcode 15+ or the Swift command-line tools)

No other dependencies. Shaders are compiled from source when the app starts, so the separate Metal
toolchain isn't needed.

## Build and run

```bash
swift run
```

For a faster build:

```bash
swift build -c release && .build/release/LeggaraEngine
```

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
.build/debug/LeggaraEngine --snapshot out.png 2560x1600 --weather 0.5 --time 18.5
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

## Project structure

```
Package.swift
Sources/LeggaraEngine/
  main.swift          App, window and control panel; snapshot mode
  Renderer.swift      All GPU resources and the per-frame pass list
  Camera.swift        Orbit camera          EngineView.swift   Mouse and trackpad input
  Weather.swift       Weather settings and lightning
  TimeOfDay.swift     Sun, moon and clock
  Atmosphere.swift    CPU side of the sky model
  WeatherAudio.swift  Synthesized rain and thunder
  *.metal             Shaders: Terrain, Materials, Water, Clouds, Sky, Vegetation, Weather, Post
```

[CLAUDE.md](CLAUDE.md) has a more detailed architecture overview and the project conventions.
