# Leggara Engine

A real-time landscape renderer for macOS, written in Swift + Metal as a Swift package (no Xcode project).
1024×1024 m procedural terrain with lakes, volumetric clouds, weather, vegetation, time of day and a
physically based HDR pipeline.

## Build and run

```bash
swift build                      # debug build
swift run                        # opens the window
swift build -c release && .build/release/LeggaraEngine   # faster CPU side
```

The offline Metal compiler isn't installed on this machine: all `.metal` files are **compiled from
source at runtime** (`Renderer.makeLibrary`). A shader error therefore shows up as
`Pipeline creation failed: …` when the app starts, not at `swift build`. Every new `.metal` file must
be added to `resources:` in `Package.swift`.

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
  `LEGGARA_SNAPSHOT_SPIN=0.01` turns the camera between frames (TAA ghosting check).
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
| `Terrain.metal` | heightmap generation, terrain lighting bake (shadow height + AO), materials, shading |
| `Materials.metal` | procedural material texture generation (grass, rock, sand, dirt, snow) |
| `Water.metal` | shore distance field, waves, water shading, underwater |
| `Clouds.metal` | cloud noise bake, ray marching, cloud shadow map, rain/light shafts |
| `Sky.metal` | atmosphere LUTs, sun, moon phases, stars, Milky Way |
| `Vegetation.metal` | grass and tree placement, geometry and shading |
| `Weather.metal` | rain streaks, lightning bolts |
| `Post.metal` | TAA, auto-exposure, bloom, color grading, tone mapping |
| `Weather.swift` / `TimeOfDay.swift` | weather curves, lightning sim / sun, moon, clock |
| `TerrainTextures.swift` | loads the photographed terrain textures from `resources/textures/landscape` (procedural fallback) |
| `MeshAssets.swift` | loads the glTF tree models (`resources/mesh/trees/tree`) and grass clumps (`resources/mesh/grass`); procedural trees/blades are the fallback |

## Conventions

- **Uniform structs exist twice** (Swift in `Renderer.swift`, MSL in the shader). Keep field order
  and types identical; use `SIMD4<Float>`/`float4` packing to avoid alignment surprises.
- Some helpers are deliberately duplicated across shader files (each is compiled as its own library):
  `sampleSky`, `srgbToLinear`, `objectShadow`, `terrainSunVisibility`, and **`forestDensity`**
  (Vegetation.metal places trees, Terrain.metal darkens the floor — keep them identical).
- Lighting is linear HDR; artist colors are written in sRGB and converted with `srgbToLinear`.
- Tunables live in `*Config` enums at the top of `Renderer.swift` and in `Weather.swift` curves.
- Comments explain *why* in plain language; keep that style.
- Preview PNGs in the project root are deliverables shown to the user; scratch renders go in the
  session scratchpad.
