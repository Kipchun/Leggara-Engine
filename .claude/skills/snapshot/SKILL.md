---
name: snapshot
description: Render Leggara Engine offscreen snapshots of the standard views, check how they look, compare before/after or Metal against Vulkan, and measure GPU frame time at 2560x1600. Use after any rendering change, to compare before/after, or when asked how the engine looks or performs.
---

# Snapshot and review

Rendering changes are verified with offscreen snapshots (screen capture isn't available on the Mac
this was developed on). `ENGINE` below is the built program: `build/LeggaraEngine` with Make or
Ninja (macOS, Linux), `build\Release\LeggaraEngine.exe` with Visual Studio (Windows). `IMGDIFF` is
`build/imgdiff` (`build\Release\imgdiff.exe`).

## 1. Build

```bash
cmake --build build --config Release 2>&1 | grep -E "error|warning: "
```

On macOS use the CMake in `.tools/` (see CLAUDE.md). The build also compiles the shaders. Metal
compiles its shaders when the app starts: if a snapshot prints `Pipeline creation failed`, the
message names the shader problem.

## 2. Render the views that the change affects

Write scratch images to the session scratchpad, not the project. Standard views
(`--camera yaw,pitch,distance,targetY,targetX,targetZ`):

| View | Arguments |
|---|---|
| Overview | `--weather 0.25` |
| Ground level | `--weather 0.25 --camera 2.2,-0.05,120,40,-288,283` |
| Shore close-up (heaviest) | `--weather 0.25 --camera 0.6,0.3,40,18,-265,318` |
| Lake with trees | `--weather 0.25 --camera 0.8,0.12,90,70,-150,60` |
| Meadow (grass, shadows) | `--weather 0.25 --camera 2.6,0.08,12,45,-200,150` |
| Mountains from above | `--weather 0.25 --camera 3.8,0.35,500,60,150,0` |
| Toward the sun | `--weather 0.3 --time 15 --camera 2.11,-0.25,140,90,-100,-60` |
| Storm | `--weather 1 --camera 2.2,-0.05,120,40,-288,283` |
| Sunset over the lake | `--weather 0.3 --time 18.85 --camera 3.3,0.08,60,25,-288,283` |
| Night sky | `--weather 0.05 --time 0.5 --moon 0 --camera 3.2,-0.4,40,60,-288,283` |
| Underwater | `--weather 0.25 --camera 0.6,-0.5,4,15,-288,283` |

```bash
ENGINE --snapshot "$SCRATCH/view.png" <arguments> | tail -3
```

- Vulkan snapshots end with `Vulkan validation messages: N`; anything above 0 is a bug to look at
  (the messages are printed above it).
- Scripts with several views: run them in bash (or PowerShell) with each view's arguments split
  into words; zsh doesn't split an unquoted variable, and the app then renders the default view.
- For detail, render at `2560x1600` and crop (macOS: `sips -c HEIGHT WIDTH --cropOffset Y X in.png --out crop.png`).
- Compare with and without a feature where possible (`--no-post`, env vars in CLAUDE.md).

**Comparisons.** For a change that should look the same (a refactor, a shader port), render both
with `LEGGARA_FIXED_CLOCK=1`, so any pixel difference comes from the change, and compare with
`IMGDIFF a.png b.png 0,0,1280,800 diff.png` (the diff image is |b − a| × 16; look at it). Two
identical runs differ by under 0.01/255 on average. The storm view (random lightning) and the
procedural grass/tree fallback stay noisy. Where both backends exist (macOS), Metal and Vulkan
renders of the same view differ by under 1/255 on average with no color shift; more means one of
them is wrong.

## 3. Look at every image

Read the PNGs and check for: black or blown-out areas, banding, repeating patterns, hard seams,
shimmer or ghosting (`LEGGARA_SNAPSHOT_SPIN=0.01`), dark or inside-out grass and leaves (winding),
and a camera that ended up underground.

## 4. Measure

```bash
LEGGARA_VALIDATION=0 ENGINE --snapshot "$SCRATCH/b.png" 2560x1600 <arguments> | grep GPU
```

Budget: under 16.6 ms. Measure overview, rain (`--weather 0.5`), storm (`--weather 1`) and the shore
close-up. Numbers vary ±1 ms between runs; re-run anything surprising, and wait ~20 s first if many
renders just ran. Vulkan validation must be off for timing (`LEGGARA_VALIDATION=0`). Vulkan on macOS
runs through MoltenVK: don't judge Vulkan performance from it.

## 5. Report

State what was checked (which backend and GPU), what was seen, the frame times (before → after
when relevant), the validation count for Vulkan runs, and anything not verified (for example
motion, which stills can't show). Copy only images worth showing the user into `images/` with
descriptive names.
