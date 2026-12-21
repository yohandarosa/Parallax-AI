<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="Parallax AI, a blue planetary limb crossed by a white orbit">
</p>

<h1 align="center">Parallax AI</h1>
<p align="center">
  <strong>An AI-native universe explorer.</strong><br><br>
  331,312 real stars mapped in 3D from ESA’s Gaia space telescope data.<br>
  One UIView. Zero subviews.<br>
  An on-device AI agent that decides what to show, where to go and how to present it.<br><br>
  <strong>No cloud. No typing. Just tap to explore.</strong>
</p>

<p align="center">
  <strong>21,504</strong> trainable parameters &nbsp; · &nbsp;
  <strong>1</strong> Metal draw for the star field &nbsp; · &nbsp;
  <strong>1,571</strong> exoplanets
</p>

<p align="center">
  <img src="Docs/Media/approach.gif" width="30%" alt="Flying through the Gaia star field toward TRAPPIST-1">
  <img src="Docs/Media/photosphere.gif" width="30%" alt="Zooming in on the simulated photosphere of TRAPPIST-1">
  <img src="Docs/Media/system.gif" width="30%" alt="Seven planets on simulated orbits around TRAPPIST-1, with planet e highlighted">
</p>

<p align="center">
  <a href="#flight-to-trappist-1"><strong>Watch the full flight to TRAPPIST-1</strong></a> ·
  <a href="#the-on-device-ai-guide">On-device AI</a> ·
  <a href="#ios-performance-with-zerokit-and-metal">ZeroKit &amp; Metal</a> ·
  <a href="Benchmarks/README.md">Benchmarks</a> ·
  <a href="#from-gaia-to-3d">3D data</a> ·
  <a href="Docs/Reference.md">Field guide &amp; credits</a> ·
  <a href="#run-it">Run it</a>
</p>

## Flight to TRAPPIST-1

https://github.com/user-attachments/assets/9b0adb09-4f93-43fb-8344-b9243a1a1e16

## The on-device AI guide

Tap **Explore with AI**. The camera centers on a star, moves in close and pulls back to reveal its planets. Spend time inspecting systems and the guide learns to favor them. Open **Settings → AI Inspector** to see how it chose the next stop.

### Training a model to choose the next view

I framed exploration as a ranking problem. Swift searches **331,312 Gaia sources** and proposes up to **11 destinations**, even when the map displays only the nearest 310. Each [candidate](App/AI/GuideFeatures.swift) becomes eight tokens describing the action, its strength, distance, brightness contrast and repetition. FunctionGemma scores it using the difference between the final **Yes** and **No** logits. Swift maps the winning action back to an existing catalog ID and its measurements.

I [trained a rank-8 LoRA adapter](Training/train.py) on the last MLP projection of FunctionGemma 270M IT. Caching frozen activations let me update just **21,504 parameters**. The [12,000 scenarios](Training/Dataset.swift) pair real observations with scripted navigation preferences. Training, validation and test sets use disjoint Gaia IDs.

| First choice matching the scripted teacher | Original rules | Base INT8 | LoRA | Shipped INT8 |
|---|---:|---:|---:|---:|
| Stellar action · 600 trials | 69.83% | 37.83% | 75.33% | **74.67%** |
| Planet and comparison metric · 600 trials | — | 21.50% | 61.33% | **61.33%** |

The shipped model matched the teacher on **448 of 600** stellar choices, up from **419** with the original rules. The original planet rules picked only a destination. These [results](Training/Artifacts/metrics.json) measure imitation before personalization. Some encoded inputs recur across splits. Visitor satisfaction remains unmeasured.

### Learning from a visit

An [eight-feature LinUCB policy](App/AI/SessionGuide.swift) updates locally while the model weights stay frozen. A long look, a comparison or a quick exit changes the ranking. Autoplay alone earns no reward. Swift combines the ranking with topic and framing preferences, then selects a camera move and fills the panel from the catalog.

In the [session test](Tests/CheckSession.swift) with **Adaptive** focus, the same shortlist and model scores lead to different choices. Repeated quick exits shift the guide from planets to stellar size. In a separate session, four positive color interactions steer it toward a light comparison.

[Training notes and limitations](Training/README.md) · [Adapter weights](Training/Artifacts/Parallax-r8.safetensors) · [Session tests](Tests/CheckSession.swift)

## iOS performance with ZeroKit and Metal

### Running the guide off the main actor

After [training](Training/train.py) merges the adapter, the [PyTorch exporter](Training/export.py) quantizes projection matrices per row and keeps only the **22 token embeddings** needed by the action format. All 18 transformer layers fit alongside the scoring head in a **96.4 MiB** file.

I wrote the [forward pass in Swift](App/AI/GuideModel.swift). A dedicated actor batches candidates on the CPU. Accelerate converts one INT8 matrix at a time into a reusable scratch buffer and runs FP32 matrix multiplication. The renderer can keep moving while the guide evaluates its next destination.

**1,200 of 1,200 decisions** matched the frozen PyTorch reference when [replayed in Swift](Benchmarks/Results/replay-m4-pro.txt). The largest absolute score difference across 720 inputs was 0.000237. This checks the fidelity of the port separately from the teacher evaluation above.

### One custom UIView for the explorer, one draw for the stars

The entire explorer lives in [`ZeroKitIOSCanvasView`](Vendor/ZeroKit/Sources/ZeroKitIOS/ZeroKitIOSCanvasView.swift), a custom UIKit `UIView` subclass backed by a `CAMetalLayer`. [ZeroKit](https://github.com/OskarGroth/ZeroKit), by Oskar Groth and Cindori, draws the controls, typography and glass. I added a [custom backdrop hook](Vendor/ZeroKit/Sources/ZeroKitCore/Compositor/Compositor.swift) so the sky and interface share the Metal compositor. Glass panels sample the live scene as you fly.

[Explorer.loadView()](App/UI/Explorer.swift) assigns the canvas directly to the controller. A button is a draw command and a hit region. Opening Settings changes the commands sent to Metal without adding UIKit controls. The view count starts at the canvas and includes its descendants. It excludes the [window](App/Application.swift) and UIKit’s own hosting hierarchy. If initialization fails, a label replaces the canvas.

Turn on **Settings → Performance & AI** to watch the view count while exploring. Across two [simulator traces](Benchmarks/README.md#how-much-work-reaches-metal), **all 1,200 sampled frames recorded one canvas and zero subviews**.

```swift
// Explorer.swift
canvas.compositor.customBackdrop = sky.draw

// Sky.swift
encoder.setVertexBuffer(buffer, offset: 0, index: 0)
encoder.setVertexBytes(&uniforms, length: MemoryLayout<Frame>.stride, index: 1)
encoder.setVertexBuffer(membership, offset: 0, index: 2)
encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: submittedCount)
```

The [renderer](App/Rendering/Sky.swift) uploads **331,312 × 40 bytes** of stellar records once. A camera move updates **80 bytes** of uniforms. A range change adjusts the vertex count because the buffer is sorted by distance. The vertex shader projects each point. CPU picking uses the same camera basis on demand.

When the camera approaches a system, the shader hides the host point. The same [procedural photosphere](App/Rendering/Photosphere.swift) stays on screen as the [orbits](App/Rendering/Orrery.swift) appear.

### What changes when the sky gets 1,069× larger?

| Sources submitted | Overlay | Draws per frame | CPU encode p50 (ms) | CPU encode p95 (ms) |
|---:|:---|---:|---:|---:|
| 310 | Glass | 11 | 0.498 / 0.731 | 1.234 / 1.720 |
| 8,703 | Glass | 11 | 0.553 / 1.218 | 1.073 / 1.999 |
| **331,312** | **Glass** | **11** | **0.449 / 1.330** | **0.566 / 1.874** |
| 331,312 | Flat | 4 | 0.243 / 0.540 | 0.463 / 0.746 |
| 331,312 | Sky only | 1 | 0.219 / 0.404 | 0.533 / 0.678 |

Each pair shows the [first run](Benchmarks/Results/frames-simulator.csv) and [repeat](Benchmarks/Results/frames-simulator-repeat.csv) on an M4 Pro, iPhone 18 Pro simulator, Debug. Each scene used 30 warmup frames and 120 samples. The star field stayed at **one draw** as the catalog grew. The GPU still processes every submitted vertex.

**Why ZeroKit?** The same Metal compositor draws the sky, samples it for glass and draws the controls. At full range the flat overlay added three draws, and switching to glass added seven more. These are costs within ZeroKit. CPU encoding varied across runs. A speed comparison with UIKit or SwiftUI needs an equivalent second implementation and measurements on physical hardware.

### SwiftUI Canvas vs. Metal

> **300,000 stars. From 9.7 to 60 updates per second.**
>
> **6.2× higher rendering update rate with Metal.**<br>
> One draw call.

![Rendering updates per second on the iPhone 18 Pro simulator. SwiftUI Canvas 9.7, grouped Canvas 15.2, Metal 60.0.](Docs/Media/starfield-benchmark.svg)

The chart shows the first three six-second passes of [run two](Benchmarks/StarfieldLab/Results/simulator-2.csv) on an iPhone 18 Pro simulator running on an M4 Pro. The **6.2×** peak compares the slowest individual-circle Canvas pass (58 updates) with Metal (360 updates) on the same flight.

Across [both Release runs](Benchmarks/StarfieldLab#results), grouping circles into paths brought Canvas to **14.92–15.00 updates/s**. Metal sustained **60 updates/s**, or **4.00–4.02×** the optimized Canvas rate.

The benchmark counts drawing callbacks and command submissions. Displayed FPS on a physical iPhone remains unmeasured. Both versions use the same SwiftUI overlay, so this test isolates the star renderer and excludes ZeroKit.

[Run the iOS comparison](Benchmarks/StarfieldLab#run-it) · [Raw samples](Benchmarks/StarfieldLab/Results) · [Offscreen macOS Canvas benchmark](Benchmarks/README.md#what-does-swiftui-canvas-cost)

### Search and guide latency

In a separate **native macOS** benchmark on the same M4 Pro, the full search took **5.98 ms** and tap picking took **1.91 ms**. A complete guide decision took **46.64 ms** including search, feature extraction, Q8 inference and session ranking. Each figure is the median of 40 warm trials.

[Reproduce the measurements](Benchmarks/README.md) · [ZeroKit integration](Vendor/ZeroKit/README.md) · [Frame sampler](App/Rendering/FrameBenchmark.swift)

## From Gaia to 3D

**Where is Proxima Centauri?** In the bundled catalog, Gaia source `5853498713190525696` sits at **(+0.90268, −0.93719, −0.04357) parsecs** relative to the Sun. The length of that vector is about **1.302 pc**, or **4.246 light-years**. SIMBAD supplies the name. The same calculation works for a star with no known name.

### From a telescope measurement to a Metal vertex

1. **Estimate distance.** As Gaia moves around the Sun, a nearby star appears to shift against the distant sky. The [Gaia Catalogue of Nearby Stars](https://doi.org/10.1051/0004-6361/202039498) uses parallax measurements and their uncertainties to infer distance distributions. The app reads the published median and the 16th and 84th percentiles. Some median distances exceed 100 pc.
2. **Fetch positions offline.** The [importer](Tools/catalog.py) sends this ADQL query to the [GAVO TAP service](https://dc.g-vo.org/tableinfo/gcns.main). The catalog already provides Sun-centered Galactic Cartesian coordinates in parsecs, based on the median distance. We preserve those coordinates.

```sql
SELECT source_id, xcoord_50, ycoord_50, zcoord_50, dist_50,
       phot_g_mean_mag, phot_bp_mean_mag, phot_rp_mean_mag
FROM gcns.main
```

3. **Check and pack.** The importer verifies unique IDs, checks the nearest 10,000 rows against a second query and requires `abs(√(x² + y² + z²) − 1000 × dist_50) < 0.001 pc`. This checks units and file consistency. Each row packs a 64-bit ID, seven Float32 values and four padding bytes. Sorted by distance, the file totals **13,252,480 bytes**.
4. **Fly through the catalog.** [Swift](App/Catalog/Stars.swift) converts `dist_50` from kiloparsecs to light-years using `1,000 × 3.261563777`. [Metal](App/Rendering/Sky.swift) subtracts the camera position, projects the result onto its right, up and forward axes, then uses perspective division. Nearby stars move farther across the screen during a sideways flight. The catalog stays fixed in memory.

### Which parts are observations?

The headline counts **331,312 distinct GCNS IDs**. Several layers describe the same stars. Adding their row counts would double-count objects.

| Source | Bundled records | Purpose |
|---|---:|---|
| ESA Gaia / DPAC · [GCNS](https://dc.g-vo.org/tableinfo/gcns.main) | 331,312 | Positions, photometry, distances, parallaxes and [proper motions](Tools/astrometry.py) |
| [GCNS cluster membership](https://dc.g-vo.org/tableinfo/gcns.hyacob) | 920 + 212 | Likely members of the Hyades and Coma Berenices |
| [Gaia DR3 GSP-Phot](https://doi.org/10.1051/0004-6361/202243462) | 125,619 | [Estimated stellar radii](Tools/radii.py) in solar units |
| [CDS / SIMBAD](https://doi.org/10.1051/aas:2000332) | 268,824 matches | [Identifiers and classifications](Tools/simbad.py), including 72,051 spectral types |
| [NASA Exoplanet Archive · PSCompPars](https://doi.org/10.26133/NEA13) | 1,571 planets, 1,070 hosts | [Orbital parameters, radii and discovery data](Tools/planets.py) |
| [Gaia DR3 via GAVO](https://dc.g-vo.org/tableinfo/gaia.dr3lite) | 42,353 directions | [Tangent-plane projections](Tools/fields.py) for offline checks around four Hubble pointings. 19 IDs also occur in GCNS |
| [ESA/Hubble and NASA](Docs/Reference.md#photographies-hubble) | 4 photographs | Orion, Omega, Butterfly and Ring nebulae, each with its own image credit |

**Orbits.** Swift solves Kepler’s equation with accelerated time for 1,413 paths. Of those, 1,205 use catalog eccentricities and 208 use dashed circles for unknown eccentricity. The other 158 planets have no plotted orbit. Starting phases, inclinations, apparent sizes and procedural surfaces are illustrative. The optional habitable-zone ring uses [Kopparapu et al. (2014), Table 1](https://arxiv.org/abs/1404.5292).

**Nebulae.** Inspired by [Gaia Web](https://ejtaal.github.io/gaia-web/gaia-web-starfield.html), the [nebula renderer](App/Rendering/Nebula.swift) uses image brightness to separate three textured layers. The relief is simulated. The map fades as the photograph opens. Only stars captured in the original exposure remain. The DR3 field extracts are retained for offline checks.

[Source files, credits and reconstruction steps](Docs/Reference.md#provenance) · [Catalog checks](Tests/Check.swift)

## Run it

Development happens on `develop`. The `main` branch tracks releases.

Open [ParallaxAI.xcodeproj](ParallaxAI.xcodeproj) in Xcode 26 or newer. Choose **Parallax AI**, pick an iPhone simulator running iOS 17 or newer and press **⌘R**. Select a signing team for a physical device.

The default guide and catalogs ship in the app. **Settings → Guide** also offers local rules and Apple Intelligence on supported devices. The optional SIMBAD lookup opens an external website.

ZeroKit is a [local Swift package](Vendor/ZeroKit/Package.swift). The [integration notes](Vendor/ZeroKit/README.md) cover the backdrop and gesture changes. Regenerate the project with `xcodegen generate` after editing [project.yml](project.yml).

```bash
bash Tools/check.sh           # Catalogs, picking, gestures and orbital math
bash Tools/check-session.sh   # Guide decisions and feedback
bash Training/replay.sh       # Swift vs. frozen PyTorch scores
bash Benchmarks/run.sh        # Native Swift timings
python3 Benchmarks/frames.py  # Validate the two simulator traces
python3 Benchmarks/canvas.py  # Validate the SwiftUI Canvas runs
```

## License and credits

Parallax AI’s original source code is available under the [MIT License](LICENSE). The following components retain their own terms.

- [ZeroKit](Vendor/ZeroKit/LICENSE) by Oskar Groth / Cindori ships under its own MIT license.
- The FunctionGemma weights and adapter are subject to the [Gemma Terms of Use](https://ai.google.dev/gemma/terms). See the [model modification notice](Data/NOTICE.txt).
- The [astronomical catalogs](Docs/Reference.md#provenance), [SIMBAD database](Docs/Reference.md#sources-et-reproductibilité) and [Hubble images](Docs/Reference.md#photographies-hubble) have separate credits and usage terms.
