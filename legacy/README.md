# Legacy: the Swift + Metal app

This is the original Leggara Engine, written in Swift and Metal, kept as the reference the C++
version was checked against (port plan phases 2–4 in `../PORT_PLAN.md`). It is no longer
developed: new work goes into the C++ version in `../cpp`.

It still builds and runs on macOS:

```bash
swift build --package-path legacy
legacy/.build/debug/LeggaraEngine          # run from the project root, so it finds resources/
legacy/.build/debug/LeggaraEngine --snapshot out.png 1280x800 --weather 0.25
```

Its Metal shaders in `Sources/LeggaraEngine/*.metal` are a frozen copy, generated from
`../Shaders/*.slang` as they were when the app was retired; later shader changes don't reach it.
