# Leggara Engine: Progress

A real-time landscape renderer for macOS in Swift + Metal. This file tracks what's built, how it
performs, what's still rough, and what's planned next.

_Last updated: 19 November 2026_

## Built so far

| Area | What's in | Preview |
|---|---|---|
| **Terrain** | 1024 × 1024 m heightmap on a 1 m grid (~2 M triangles), generated on the GPU from layered and ridged noise | [terrain-preview](images/terrain-preview.jpg) |
| **Camera** | Orbit, pan and zoom (mouse, trackpad, pinch); double-click to reset | |
| **Clouds** | Ray-marched volumetric clouds, wind drift, cloud shadows on the ground | [clouds-preview](images/clouds-preview.jpg) |
| **Weather** | One slider from clear to thunderstorm: cloud cover, rain shafts, rain streaks, forked lightning, synthesized rain and thunder audio | [weather-storm](images/weather-storm.jpg), [weather-lightning-night](images/weather-lightning-night.jpg) |
| **Water** | Volumetric lakes: absorption by depth, refraction, caustics, screen-space reflections, shore waves that break into foam, wind gusts, rain ripples, underwater view with Snell's window | [water-shore](images/water-shore.jpg), [water-underwater](images/water-underwater.jpg), [water-from-above](images/water-from-above.jpg) |
| **Sky and HDR** | Physically based atmosphere (Rayleigh, Mie, ozone), linear HDR lighting, ACES tone mapping, auto-exposure | [sky-ground-level](images/sky-ground-level.jpg) |
| **Terrain lighting** | Mountain shadows, ambient occlusion, light shafts through cloud gaps | [terrain-shadows](images/terrain-shadows.jpg), [light-shafts-low-sun](images/light-shafts-low-sun.jpg) |
| **Anti-aliasing** | TAA with history clipping, temporal upscaling from 75% resolution, dynamic resolution (60–85%) | |
| **Materials** | Five procedural materials (grass, rock, sand, dirt, snow), height-blended, triplanar rock, no visible tiling, GGX specular, wet surfaces in rain | [terrain-materials-ground](images/terrain-materials-ground.jpg), [terrain-materials-sand-closeup](images/terrain-materials-sand-closeup.jpg) |
| **Vegetation** | GPU-placed swaying grass near the camera, ~3,500 conifers in forest clusters, indirect drawing | [vegetation-meadow](images/vegetation-meadow.jpg), [vegetation-forests](images/vegetation-forests.jpg) |
| **Object shadows** | Three-cascade shadow map: trees and grass cast onto terrain, vegetation and water | [vegetation-lake](images/vegetation-lake.jpg) |
| **Time of day** | Real solar path, twilight, moonlight, stars; sliced re-bake of mountain shadows as the sun moves | [time-6](images/time-6.jpg), [time-sunset-lake](images/time-sunset-lake.jpg), [time-23](images/time-23.jpg) |
| **Bloom and grading** | Physically based bloom, color grading that shifts with time of day and weather | [bloom-sun-on](images/bloom-sun-on.jpg) vs [bloom-sun-off](images/bloom-sun-off.jpg) |
| **Night sky** | Moon phases (sphere-shaded, earthshine), Milky Way with dust lanes, washout by a bright moon | [sky-milky-way](images/sky-milky-way.jpg), [night-new-moon](images/night-new-moon.jpg), [night-full-moon](images/night-full-moon.jpg) |
| **Tooling** | Offscreen snapshot mode with GPU timing, `CLAUDE.md`, `/snapshot` skill, `.gitignore` | |

## Performance

GPU time per frame at 2560 × 1600 (Retina), fixed 75% internal resolution, median of 16 frames.
Budget for 60 fps: **16.6 ms**.

| View | Time |
|---|---|
| Fair weather overview | ~16 ms |
| Ground level | 12–13 ms |
| Storm | ~18 ms |
| Shore close-up | ~16–17 ms |
| Night sky | 12.6–13.7 ms |

The heaviest views run slightly over budget; in the app, dynamic resolution renders a little smaller
to hold the frame rate. The app has only been run as a debug build so far.

## Known limitations

- **Trees** are low-poly cones and look stylized up close.
- **Grass** stops at 90 m; distant fields are texture only.
- **Tree shadows** fade out beyond 600 m.
- **Terrain** is drawn at full detail everywhere, which costs frame time.
- **Water reflections** show off-screen objects, stars, the Milky Way and the moon disk as plain sky color.
- **Underwater** has no light shafts.
- **The moon's surface** is noise, not a real map.
- **Small ponds** next to big lakes get a little foam they shouldn't.
- **Lightning flicker** is slightly smoothed by TAA.
- **Motion** has only been checked with still snapshots, not by watching the live app.

## Planned and possible additions

### Next up: performance
- [ ] Release build as the default way to run
- [ ] Terrain level of detail (fewer triangles in the distance) and GPU culling
- [ ] Spend the time saved on higher resolution or heavier effects

### Visual
- [ ] Better trees: branch geometry or textured cards, with lower-detail versions far away
- [ ] Grass further out, or a far-field grass texture
- [ ] Underwater light shafts
- [ ] Reflections of the stars, moon and Milky Way on the water
- [ ] Bounced light, so shaded ground isn't as dark
- [ ] A real moon texture

### World and gameplay
- [ ] Larger worlds (streaming terrain tiles)
- [ ] Rivers and waterfalls
- [ ] Wildlife or ambient particles (birds, insects, falling leaves)

### Audio
- [ ] Wind, and rain that sounds different on water and on ground
- [ ] Thunder that echoes off the terrain
- [ ] Ambient sound by time of day (birds by day, insects at night)

### Engine and tooling
- [ ] Settings panel (graphics quality presets)
- [ ] First-person or free-flying camera mode
- [ ] Automated snapshot comparison to catch visual regressions
