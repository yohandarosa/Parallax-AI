# Measuring Parallax AI

21 December 2026 · MacBook Pro · Apple M4 Pro, 14 CPU cores · 24 GB · macOS 27.0.1 · Xcode 27.2 · Swift 6.4.2

## How much work reaches Metal?

Run the **Parallax AI** scheme in Debug. From the idle home map, open **Settings** and tap the speedometer next to Close. Keep the app in the foreground. The results appear after 600 submitted frames. Close the report to restore the previous map range.

The [frame sampler](../App/Rendering/FrameBenchmark.swift) holds the camera, text and panel bounds fixed. Each scene gets 30 warmup frames and 120 measurements. The last scene swaps the glass panel for a flat rounded rectangle. Both panels use ZeroKit. The test excludes marker thumbnails, guided flights and the live diagnostics overlay.

| Sources | Panel | Median draws | Encode p50 | Encode p95 | Median step |
|---:|:---|---:|---:|---:|---:|
| 310 | Glass | 11 | 0.928 ms | 1.625 ms | 16.7 ms |
| 8,703 | Glass | 11 | 1.244 ms | 1.651 ms | 16.7 ms |
| 331,312 | Glass | 11 | 0.894 ms | 1.338 ms | 16.7 ms |
| 331,312 | Flat | 4 | 0.385 ms | 0.676 ms | 16.7 ms |

[Result screen](Results/simulator.png) · iPhone 18 Pro simulator · iOS 27.2 · Debug with app Swift optimization set to `-O`.

ZeroKit reports the draw count across the whole frame. The star field consumes one point draw in every row. The glass panel added seven draws and about 0.51 ms of median CPU encoding at full range in this run.

The [compositor](../Vendor/ZeroKit/Sources/ZeroKitCore/Compositor/Compositor.swift) times command buffer creation through commit. Scene construction, drawable acquisition and GPU completion fall outside that timer. Step measures the interval between scene builds. These simulator results cannot establish physical iPhone FPS, GPU cost, energy use or a speedup over another UI framework. Small differences between ranges may reflect scheduling noise. Use the same control on hardware to compare devices.

## How long does a decision take?

```bash
bash Benchmarks/run.sh
```

[Native Swift harness](Run.swift) · [First run](Results/catalog-m4-pro.txt) · [Second run](Results/catalog-m4-pro-repeat.txt)

The script compiles production Swift sources with `-O` and Accelerate on macOS. Each row has five warmups and 40 measured trials. Median is the mean of the two middle values. Nearest-rank p95 is the 38th sorted sample. Checksums matched between runs.

| Operation | Median | p95 | Repeat median |
|---|---:|---:|---:|
| Build and release discovery index | 460.432 ms | 474.913 ms | 459.927 ms |
| Pick among 310 sources | 0.0007 ms | 0.0008 ms | 0.0007 ms |
| Pick among 8,703 sources | 0.0252 ms | 0.0259 ms | 0.0209 ms |
| Pick among 331,312 sources | 1.915 ms | 2.020 ms | 1.916 ms |
| Search 331,312 rows | 5.976 ms | 6.145 ms | 6.057 ms |
| Q8 inference, eight actions | 35.851 ms | 36.761 ms | 36.153 ms |
| Search, features, inference and session ranking | 46.636 ms | 47.304 ms | 47.118 ms |

Picking uses a 402 × 874 point viewport and moves the tap horizontally. Search starts at catalog row zero with one visited source and a deterministic sequence of scan offsets. The end-to-end row measures variable shortlists with the exploration override disabled. It includes feature construction and ranking. Catalog loading, model initialization, task scheduling and animations are excluded. The app’s AI Inspector begins its decision timer after search.

## Does the Swift model reproduce the reference?

```bash
bash Training/replay.sh
```

[Swift output](Results/replay-m4-pro.txt) · [Frozen scores](../Training/Artifacts/reference.json) · [Model evaluation](../Training/Artifacts/metrics.json)

The shipped Swift model reproduced all **1,200** PyTorch top choices using 720 distinct input sequences. Maximum absolute score difference was **0.000237**. Agreement with the scripted teacher was **448/600** for stellar actions and **368/600** for planetary actions. These tests evaluate the frozen reranker before session feedback. The teacher encodes navigation preferences, so the scores cannot establish whether people enjoy a tour.
