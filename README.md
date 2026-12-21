<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="Parallax, a blue planetary limb crossed by a white orbit">
</p>

<h1 align="center">Parallax</h1>
<p align="center">
  <strong>An AI-native universe explorer.</strong><br><br>
  331,312 real celestial objects. One UIView.<br>
  An on-device AI guide that decides what to show, where to go and how to present it.<br><br>
  <strong>No cloud. No chatbot. Just exploration.</strong>
</p>

<p align="center">
  <img src="Docs/Media/approach.jpg" width="30%" alt="TRAPPIST-1 centered in the Gaia star field">
  <img src="Docs/Media/photosphere.jpg" width="30%" alt="A simulated close-up of TRAPPIST-1">
  <img src="Docs/Media/system.jpg" width="30%" alt="The same star viewed from the orbit of TRAPPIST-1 e">
</p>

<p align="center">
  <a href="Docs/Media/Parallax-TRAPPIST-1.mp4"><strong>Watch the flight to TRAPPIST-1</strong></a> ·
  <a href="Benchmarks/README.md">Benchmarks</a> ·
  <a href="Docs/Reference.md">Field guide &amp; credits</a> ·
  <a href="#run-it">Run it</a>
</p>

## One button for 331,312 possible destinations

Pinch through the solar neighborhood yourself, or tap **Explore with AI**. A point of light drifts into the center of the screen. As the camera pulls back, the same star lights up a planetary system. Touch the sky and take over.

**Where to go.** A background search scans the entire [Gaia index](App/AI/SessionGuide.swift), even when the map shows only the nearest 310 sources. It shortlists up to 11 distinct targets. Nearby stars, unusual colors, planet hosts and a random discovery compete for the next stop.

**What to show.** A [FunctionGemma 270M](App/AI/GuideModel.swift) reranker scores each action in eight tokens. Swift combines those scores with the available measurements and your preferences. Inspect a few systems and the guide learns to favor planets. Leave quickly and it can change course.

**How to present it.** The guide selects a topic, framing and comparison. Swift fills the panel with catalog values and moves the camera. Open **Settings → AI Inspector** to see the candidate count, decision time and feedback behind a visit.

Only **21,504 parameters** were trained in the rank-8 LoRA adapter. On 600 held-out stellar choices, agreement with the scripted teacher rose from **37.83% to 74.67%** after adaptation and quantization. During exploration the weights stay fixed. An eight-feature LinUCB policy learns locally, and only aggregate preferences persist. [Training and limitations](Training/README.md)

## One Metal draw for the entire star field

[ZeroKit](https://github.com/OskarGroth/ZeroKit) by Oskar Groth and Cindori gives Parallax a single canvas. The [sky renderer](App/Rendering/Sky.swift) encodes the star field into ZeroKit’s backdrop before the compositor draws glass, text and controls. The stars you see through a panel are part of the live scene.

- **13,252,480 bytes** hold the 331,312 stellar records in one resident Metal buffer. The map changes range by changing the vertex count.
- **80 bytes** describe the camera and projection for the point draw. The vertex shader projects each source and the GPU clips points outside the view.
- **One photosphere** carries the transition from a star to its system. The shader hides the corresponding catalog point while the [orrery](App/Rendering/Orrery.swift) draws the host and its planets.

### What changes when the sky gets 1,069× larger?

| Sources submitted | ZeroKit panel | Total draws | CPU encode p50 | CPU encode p95 |
|---:|:---|---:|---:|---:|
| 310 | Glass | 11 | 0.928 ms | 1.625 ms |
| 8,703 | Glass | 11 | 1.244 ms | 1.651 ms |
| **331,312** | **Glass** | **11** | **0.894 ms** | **1.338 ms** |
| 331,312 | Flat | 4 | 0.385 ms | 0.676 ms |

The draw count stayed constant with glass across all three ranges. Replacing the glass panel with a flat one saved seven draws in this test scene. The GPU still processes more vertices at full range.

Measured on an M4 Pro in the iPhone 18 Pro simulator, 120 sampled frames per scene. These timings cover CPU command encoding and submission. GPU execution and physical iPhone performance require separate measurements.

**On the same Mac**, a native Swift build scanned the full catalog in **5.98 ms** and picked a star under a tap in **1.91 ms**. Search, feature extraction, Q8 inference and session ranking together took **46.64 ms**. All three are warm medians. [Reproduce the measurements](Benchmarks/README.md)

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

Open [Parallax.xcodeproj](Parallax.xcodeproj) in Xcode 26 or newer. Choose **Parallax**, pick an iPhone simulator running iOS 17 or newer and press **⌘R**. Select a signing team for a physical device.

The default guide and catalogs ship in the app. **Settings → Guide** also offers local rules and Apple Intelligence on supported devices. The optional SIMBAD lookup opens an external website.

ZeroKit is a [local Swift package](Vendor/ZeroKit/Package.swift). The [integration notes](Vendor/ZeroKit/README.md) cover the backdrop and gesture changes. Regenerate the project with `xcodegen generate` after editing [project.yml](project.yml).

```bash
bash Tools/check.sh           # Catalogs, picking, gestures and orbital math
bash Tools/check-session.sh   # Guide decisions and feedback
bash Training/replay.sh       # Swift vs. frozen PyTorch scores
bash Benchmarks/run.sh        # Native Swift timings
```

[ZeroKit MIT license](Vendor/ZeroKit/LICENSE) · [Modified Gemma notice](Data/NOTICE.txt) · [Gemma terms](https://ai.google.dev/gemma/terms) · [SIMBAD attribution](Docs/Reference.md#sources-et-reproductibilité)
