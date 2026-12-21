# Measuring Parallax AI

21 December 2026 · MacBook Pro · Apple M4 Pro, 14 CPU cores · 24 GB · macOS 27.0.1 · Xcode 27.2 · Swift 6.4.2

## How much work reaches Metal?

Run **Parallax AI** in Debug. From the idle home map, open **Settings** and tap the speedometer next to Close. Alternatively, pass `-frameBenchmark` as a Debug launch argument. Keep the app in the foreground. The last scene intentionally hides the controls for about two seconds at 60 Hz. Close the report to restore the previous range.

The [sampler](../App/Rendering/FrameBenchmark.swift) holds the camera fixed. Glass and flat panels use the same bounds, text and close button. The sky-only control keeps the ZeroKit compositor and removes the visible overlay. All five scenes exclude markers, guided flights and the live diagnostics overlay. Each scene warms up for 30 submitted frames, then records 120. An unsuccessful submission increments the skip count and contributes no sample.

### Two runs on the same simulator

iPhone 18 Pro simulator · iOS 27.2 · M4 Pro · Debug with app Swift optimization set to `-O`. Each pair shows **first run / repeat**. Both runs used the same scene order. The first started at launch and the second from Settings.

| Sources | Overlay | Explorer views | Draws | CPU p50 (ms) | CPU p95 (ms) | Step p95 (ms) |
|---:|:---|---:|---:|---:|---:|---:|
| 310 | Glass | 1 | 11 | 0.498 / 0.731 | 1.234 / 1.720 | 23.210 / 17.314 |
| 8,703 | Glass | 1 | 11 | 0.553 / 1.218 | 1.073 / 1.999 | 16.794 / 17.324 |
| 331,312 | Glass | 1 | 11 | 0.449 / 1.330 | 0.566 / 1.874 | 16.686 / 17.354 |
| 331,312 | Flat | 1 | 4 | 0.243 / 0.540 | 0.463 / 0.746 | 16.734 / 17.301 |
| 331,312 | Sky only | 1 | 1 | 0.219 / 0.404 | 0.533 / 0.678 | 16.763 / 17.334 |

[First CSV](Results/frames-simulator.csv) · [Repeat CSV](Results/frames-simulator-repeat.csv) · [Analysis script](frames.py)

The **1,200 samples** agree on view and draw counts. Full-range glass added seven draws over flat, with median CPU differences of **0.206 ms** and **0.790 ms**. The timings varied enough that a single run would be misleading. A constant draw count says nothing about the cost of processing additional vertices or shaded pixels.

### Reading a trace

- **Views** counts the live canvas and every descendant recursively. It excludes the window, other UIKit infrastructure and accessibility elements. The Debug report shows the maximum. **Settings → Performance & AI** also shows the live count outside the benchmark.
- **Draws** counts rendering commands reported by the [compositor](../Vendor/ZeroKit/Sources/ZeroKitCore/Compositor/Compositor.swift), including the custom backdrop. The table shows the median. Sky only measures one star draw inside ZeroKit.
- **CPU** times Metal command buffer creation through commit. It excludes scene construction, waiting for an in-flight slot, drawable acquisition and GPU completion. The CSV records drawable wait separately.
- **Step** measures elapsed time between scene builds. The screen can present at a different cadence. Skipped submissions and dropped display frames measure different events.
- **GPU** uses the command buffer's own completion timestamps on device. The observer is captured at submission so late callbacks retain their frame identity. Missing or invalid timings leave an empty CSV cell. The report waits up to 0.5 seconds for late completions and only shows GPU p95 for a full set. Simulator GPU timing is intentionally omitted.
- **p50** averages the two middle samples. **p95** takes the 114th value of 120 sorted samples.

Each completed run overwrites `Library/Caches/ParallaxAI-frames.csv` in the app container and prints its path in Xcode. Copy the file before repeating. The analysis checks scene order, sample counts, the single-view invariant and sky-only draws.

```bash
python3 Benchmarks/frames.py                       # Replay both checked-in traces
python3 Benchmarks/frames.py /path/to/frames.csv   # Inspect a new capture
```

### How to compare on a physical iPhone

Use the same phone, orientation, resolution, refresh settings and build options. Let the device cool between runs. Measure at least five repetitions per variant and report each run's p50 and p95. Use Instruments with Metal System Trace for presentation and GPU work, Time Profiler for scene construction, and Allocations for memory. Record the device, OS, power mode and thermal conditions alongside the CSV.

To test a framework speed claim, keep the same star shader, camera, inputs, text, visual effects and animation timeline. Build a second implementation with a UIKit or SwiftUI overlay, alternate the order of the variants, and include UI layout and compositing in the comparison. The current benchmark isolates the cost of layers **within ZeroKit**. It cannot establish a framework speedup, battery savings or sustained iPhone FPS.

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
