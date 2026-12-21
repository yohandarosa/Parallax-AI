<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="Parallax AI, a blue planetary limb crossed by a white orbit">
</p>

<h1 align="center">Parallax AI</h1>
<p align="center">
  <strong>An AI-native universe explorer.</strong><br><br>
  331,312 real celestial objects. One UIView.<br>
  An on-device AI guide that decides what to show, where to go and how to present it.<br><br>
  <strong>No cloud. No chatbot. Just exploration.</strong>
</p>

<p align="center">
  <strong>21,504</strong> trainable parameters &nbsp; · &nbsp;
  <strong>1</strong> Metal draw for the star field &nbsp; · &nbsp;
  <strong>1,571</strong> exoplanets
</p>

<p align="center">
  <img src="Docs/Media/approach.jpg" width="30%" alt="TRAPPIST-1 centered in the Gaia star field">
  <img src="Docs/Media/photosphere.jpg" width="30%" alt="A simulated close-up of TRAPPIST-1">
  <img src="Docs/Media/system.jpg" width="30%" alt="The same star viewed from the orbit of TRAPPIST-1 e">
</p>

<p align="center">
  <a href="Docs/Media/Parallax-TRAPPIST-1.mp4"><strong>Watch the flight to TRAPPIST-1</strong></a> ·
  <a href="#the-on-device-ai-guide">On-device AI</a> ·
  <a href="#ios-performance-with-zerokit-and-metal">ZeroKit &amp; Metal</a> ·
  <a href="Benchmarks/README.md">Benchmarks</a> ·
  <a href="Docs/Reference.md">Field guide &amp; credits</a> ·
  <a href="#run-it">Run it</a>
</p>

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

In the [session test](Tests/CheckSession.swift), the same shortlist and model scores lead to different choices. Repeated quick exits shift the guide from planets to stellar size. In a separate session, four positive color interactions steer it toward a light comparison.

[Training notes and limitations](Training/README.md) · [Adapter weights](Training/Artifacts/Parallax-r8.safetensors) · [Session tests](Tests/CheckSession.swift)

## iOS performance with ZeroKit and Metal

### Running the guide off the main actor

After [training](Training/train.py) merges the adapter, the [PyTorch exporter](Training/export.py) quantizes projection matrices per row and keeps only the **22 token embeddings** needed by the action format. All 18 transformer layers fit alongside the scoring head in a **96.4 MiB** file.

I wrote the [forward pass in Swift](App/AI/GuideModel.swift). A dedicated actor batches candidates on the CPU. Accelerate converts one INT8 matrix at a time into a reusable scratch buffer and runs FP32 matrix multiplication. The renderer can keep moving while the guide evaluates its next destination.

**1,200 of 1,200 decisions** matched the frozen PyTorch reference when [replayed in Swift](Benchmarks/Results/replay-m4-pro.txt). The largest absolute score difference across 720 inputs was 0.000237. This checks the fidelity of the port separately from the teacher evaluation above.

### One UIView, one draw for the sky

[ZeroKit](https://github.com/OskarGroth/ZeroKit), by Oskar Groth and Cindori, renders the controls, typography and glass in a single `ZeroKitIOSCanvasView`. I added a [custom backdrop hook](Vendor/ZeroKit/Sources/ZeroKitCore/Compositor/Compositor.swift) so the sky and interface share the Metal compositor. Glass panels sample the live scene as you fly.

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

| Sources submitted | ZeroKit panel | Total draws | CPU encode p50 | CPU encode p95 |
|---:|:---|---:|---:|---:|
| 310 | Glass | 11 | 0.928 ms | 1.625 ms |
| 8,703 | Glass | 11 | 1.244 ms | 1.651 ms |
| **331,312** | **Glass** | **11** | **0.894 ms** | **1.338 ms** |
| 331,312 | Flat | 4 | 0.385 ms | 0.676 ms |

The draw count stayed constant with glass across all three ranges. Replacing the glass panel with a flat one saved seven draws in this test scene. The GPU still processes more vertices at full range.

Measured on an M4 Pro in the iPhone 18 Pro simulator, 120 sampled frames per scene. These timings cover CPU command encoding and submission. GPU execution and physical iPhone performance require separate measurements.

In a separate **native macOS** benchmark on the same M4 Pro, the full search took **5.98 ms** and tap picking took **1.91 ms**. A complete guide decision took **46.64 ms** including search, feature extraction, Q8 inference and session ranking. Each figure is the median of 40 warm trials.

[Reproduce the measurements](Benchmarks/README.md) · [ZeroKit integration](Vendor/ZeroKit/README.md) · [Frame sampler](App/Rendering/FrameBenchmark.swift)

## Every point has a source

The number in the headline counts the [Gaia Catalogue of Nearby Stars](https://doi.org/10.1051/0004-6361/202039498). The app keeps the Gaia source ID, converts median distances to light-years and joins other catalogs by identifier. The following layers overlap.

| Layer | Bundled records | What you see |
|---|---:|---|
| Gaia EDR3 · GCNS | 331,312 | 3D positions, distance and photometry |
| Gaia DR3 · GSP-Phot | 125,619 | Estimated stellar radii in solar units |
| CDS · SIMBAD | 268,824 | Identifications, including 72,051 spectral types |
| NASA Exoplanet Archive | 1,571 planets around 1,070 hosts | System views and planetary measurements |
| ESA/Hubble | 4 photographs | Orion, Omega, Butterfly and Ring nebulae |

Of **1,413 orbital paths**, 1,205 use catalog eccentricities. A dashed circle marks each of the 208 missing eccentricities. A further 158 planets have no plotted orbit. Swift solves Kepler’s equation with accelerated time. Viewing angles, phases, body sizes on screen and procedural surfaces are illustrative.

The Hubble plates carry their own credits. The depth effect is visual. The stellar positions come from Gaia. [Data processing, source acknowledgments and image credits](Docs/Reference.md#provenance)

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
```

[ZeroKit MIT license](Vendor/ZeroKit/LICENSE) · [Modified Gemma notice](Data/NOTICE.txt) · [Gemma terms](https://ai.google.dev/gemma/terms) · [SIMBAD attribution](Docs/Reference.md#sources-et-reproductibilité)
