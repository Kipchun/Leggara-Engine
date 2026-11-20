---
name: snapshot
description: Render Leggara Engine offscreen snapshots of the standard views, check how they look, and measure GPU frame time at Retina. Use after any rendering change, to compare before/after, or when asked how the engine looks or performs.
---

# Snapshot and review

Screen capture isn't available, so this is how rendering changes get verified.

## 1. Build

```bash
swift build 2>&1 | grep -E "error|warning|Build"
```

Shaders compile at app start: if a snapshot prints `Pipeline creation failed`, the error message
names the shader problem.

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
.build/debug/LeggaraEngine --snapshot "$SCRATCH/view.png" <arguments> | tail -1
```

For detail, render at `2560x1600` and crop with `sips -c HEIGHT WIDTH --cropOffset Y X in.png --out crop.png`.
Compare with and without a feature where possible (`--no-post`, env vars in CLAUDE.md).

For a before/after comparison that should look the same (a refactor, a shader port), render both
with `LEGGARA_FIXED_CLOCK=1`: frames then run on a fixed clock, so any pixel difference comes from
the change. Two identical runs differ by under 0.1/255 on average; the storm view (random lightning)
and the procedural grass/tree fallback (random placement order) stay noisy.

## 3. Look at every image

Read the PNGs and check for: black or blown-out areas, banding, repeating patterns, hard seams,
shimmer or ghosting (`LEGGARA_SNAPSHOT_SPIN=0.01`), and a camera that ended up underground.

## 4. Measure

```bash
.build/debug/LeggaraEngine --snapshot "$SCRATCH/b.png" 2560x1600 <arguments> | grep GPU
```

Budget: under 16.6 ms. Measure overview, rain (`--weather 0.5`), storm (`--weather 1`) and the shore
close-up. Numbers vary ±1 ms between runs; re-run anything surprising, and wait ~20 s first if many
renders just ran.

## 5. Report

State what was checked, what was seen, the frame times (before → after when relevant), and anything
not verified (for example motion, which stills can't show). Copy only images worth showing the user
into the project root with descriptive names.
