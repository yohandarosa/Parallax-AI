# ZeroKit in Parallax AI

Local Swift package with the Core and iOS sources from [Oskar Groth / Cindori](https://github.com/OskarGroth/ZeroKit), copied from main on 20 December 2026. The original snapshot did not record a commit hash. See the [MIT license](LICENSE).

The app uses the following local integration points. Retain them when updating the sources.

- The compositor calls `customBackdrop` before glass and text, and includes its draws in frame metrics.
- With `tracksTwoFingerMotion` enabled, the canvas reports changes in the midpoint and span together, including parallel movement. UIKit still handles indirect trackpad pinches with zero reported touches.
- Each submitted command buffer captures its GPU completion observer so the benchmark can match timings to individual frames.
- The canvas skips background scene submissions and flags missing drawables as unsubmitted.

The app links both products via the relative path in [project.yml](../../project.yml). No package checkout is required.
