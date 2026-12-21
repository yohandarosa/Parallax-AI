# Starfield Lab

**300,000 Gaia sources. One camera path. Three ways to draw the sky.**

The fastest SwiftUI Canvas completed about **15 updates per second**. A single Metal point draw reached **60** on the same simulated flight. Both targets use the same SwiftUI timeline, camera and overlay.

## Run it

Open [StarfieldLab.xcodeproj](StarfieldLab.xcodeproj) from a checkout of this repository. Choose an iPhone destination running iOS 17 or newer and press **Run**. Both shared schemes use Release without the debugger. For a physical device, choose your development team in Signing & Capabilities.

| Scheme | What runs | Time |
|---|---|---:|
| **GaiaCanvas** | SwiftUI Canvas with individual circles, then grouped paths, then both in reverse | 30 s |
| **GaiaCompare** | Canvas → Grouped Canvas → Metal → Metal → Grouped Canvas → Canvas | 45 s |

The flight starts automatically. Leave the app in the foreground. An interruption restarts an unfinished test. **Run again** repeats the sequence and **Share CSV** exports the samples. The project reuses [the catalog](../../Data/GCNS.bin) and [the app's camera and loader](../../App/Catalog/Stars.swift). No package downloads are required.

## Results

iPhone 18 Pro Simulator, iOS 27.2, Xcode 27.2, Apple M4 Pro host. The viewport was 402 × 874 points at 3×. Each column pair shows the [first run](Results/simulator-1.csv) and [repeat](Results/simulator-2.csv).

| Renderer | Updates/s | p95 gap (ms) | Median callback (ms) |
|---|---:|---:|---:|
| Canvas | 9.83 / 9.75 | 116.89 / 116.87 | 5.556 / 5.609 |
| Grouped Canvas | 14.92 / 15.00 | 69.80 / 79.27 | 5.109 / 5.180 |
| **Metal** | **60.00 / 60.00** | **16.98 / 16.97** | **0.288 / 0.284** |

Metal completed **4.02× and 4.00×** as many updates as the faster Canvas implementation. Against individual fills, the ratios were **6.10× and 6.15×**. A [separate SwiftUI-only run](Results/canvas-only.csv) reached 9.83 and 15.33 updates/s. Recompute the table from this directory with Python 3.

```sh
python3 summarize.py Results/*.csv
```

## What changes between passes?

- [Field.swift](Shared/Field.swift) takes the nearest 300,000 entries from the distance-sorted [Gaia Catalogue of Nearby Stars](https://doi.org/10.1051/0004-6361/202039498). Their 3D coordinates stay fixed. Camera rotation and translation create the motion. Only sources in the camera's field of view appear on screen. Six display styles encode apparent G magnitude, with missing values assigned the faintest style.
- **Canvas** projects every position on the CPU and fills an ellipse for each visible center. **Grouped Canvas** combines up to 128 same-style ellipses per path. GaiaCanvas has no custom Metal code and no ZeroKit dependency. SwiftUI controls its own graphics backend.
- [MetalSky.swift](Comparison/MetalSky.swift) uploads the same array once, projects it in a vertex shader and draws circular point sprites in one call per update. The two paths share the projection and symbol sizes. Edge antialiasing and overlapping circles can differ.

## What the timer measures

Each pass gets 1.5 seconds of warmup and 6 measured seconds. The camera follows elapsed time so a slower path skips positions instead of extending the flight. [Recorder](Shared/Measurements.swift) counts each timeline tick at most once, after Canvas drawing commands return or a Metal command buffer is committed. Rates pool two passes per renderer over 12 seconds. The table pools within-pass intervals for p95. The app also shows each pass separately.

**Updates/s measures submission cadence.** The callback timer excludes later rendering work and can include waiting for a drawable. Neither metric measures frames presented, GPU completion or end-to-end latency. The simulator uses the Mac's hardware. Both targets omit ZeroKit and the AI guide, so the comparison isolates the star rendering strategies.

For a device claim, repeat on the same physical phone with stable temperature, identical display settings and Low Power Mode off. Record presentation intervals and hitches in Instruments separately from the clean timing runs. To isolate ZeroKit, keep the same Metal sky and swap only the overlay.
