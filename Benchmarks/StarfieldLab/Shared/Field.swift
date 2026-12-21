import SwiftUI

enum Renderer: String, CaseIterable {
    case canvas = "Canvas"
    case grouped = "Grouped Canvas"
    #if COMPARE
    case metal = "Metal"
    #endif
}

struct Field {
    struct Dot {
        let position: SIMD3<Float>
        let style: UInt32
    }

    struct Style {
        let diameter: CGFloat
        let color: Color
        let rgba: SIMD4<Float>

        init(_ diameter: CGFloat, _ r: Float, _ g: Float, _ b: Float) {
            self.diameter = diameter
            color = Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b))
            rgba = [r, g, b, Float(diameter)]
        }
    }

    // Display bins only. Apparent G magnitude controls the symbol, not physical size.
    static let styles = [
        Style(0.55, 0.30, 0.36, 0.48), Style(0.8, 0.52, 0.60, 0.72),
        Style(1.05, 0.76, 0.83, 0.95), Style(1.55, 0.95, 0.97, 1),
        Style(2.40, 1, 0.94, 0.79), Style(3.60, 1, 0.89, 0.70)
    ]
    let dots: [Dot]

    init(url: URL) throws {
        let stars = try Source.load(url)
        // Group the same records once for both renderers, faintest first.
        var groups = Array(repeating: [Dot](), count: Self.styles.count)
        for star in stars.prefix(300_000) {
            let g = star.g
            let bin = !g.isFinite || g >= 18 ? 0 : g >= 15 ? 1 : g >= 12 ? 2 : g >= 9 ? 3 : g >= 6 ? 4 : 5
            groups[bin].append(Dot(position: star.position, style: UInt32(bin)))
        }
        dots = groups.flatMap { $0 }
    }

    // Pose depends on elapsed time. Slow frames never slow the flight itself.
    static func pose(at seconds: Double, size: CGSize, scale: CGFloat) -> Frame {
        let t = Float(seconds)
        let camera = Camera(radius: 12 + 6 * sin(t * 0.65), yaw: 0.6 + t * 0.14,
                            pitch: 0.22 + 0.10 * sin(t * 0.9))
        return camera.frame(width: Float(size.width), height: Float(size.height), scale: Float(scale))
    }

    func draw(_ frame: Frame, in context: inout GraphicsContext, grouped: Bool) {
        var path = Path()
        var style = Self.styles[0]
        var bin: UInt32 = 0
        var pending = 0
        for dot in dots {
            guard let p = frame.project(dot.position), p.x >= 0, p.x < frame.screen.x,
                  p.y >= 0, p.y < frame.screen.y else { continue }
            if dot.style != bin || pending == 128 {
                if pending > 0 {
                    context.fill(path, with: .color(style.color))
                    path = Path()
                    pending = 0
                }
                bin = dot.style
                style = Self.styles[Int(bin)]
            }
            let d = style.diameter
            let rect = CGRect(x: CGFloat(p.x) - d/2, y: CGFloat(p.y) - d/2, width: d, height: d)
            if grouped {
                path.addEllipse(in: rect)
                pending += 1
            } else {
                context.fill(Path(ellipseIn: rect), with: .color(style.color))
            }
        }
        if pending > 0 { context.fill(path, with: .color(style.color)) }
    }
}
