import SwiftUI

// Keep the projection and camera path identical across drawing strategies.
@main
struct CanvasBenchmark {
    static let width = 390, height = 844
    static let warmups = 5, samples = 30

    enum Mode: String, CaseIterable {
        case individual, batched
    }

    static func project(_ stars: ArraySlice<Source>, yaw: Float) -> [CGRect] {
        let frame = Camera(yaw: yaw).frame(width: Float(width), height: Float(height), scale: 1)
        var dots = [CGRect]()
        dots.reserveCapacity(stars.count / 6)
        for star in stars {
            guard let p = frame.project(star), p.x >= 0, p.y >= 0,
                  p.x < frame.screen.x, p.y < frame.screen.y else { continue }
            dots.append(CGRect(x: CGFloat(p.x) - 0.5, y: CGFloat(p.y) - 0.5, width: 1, height: 1))
        }
        return dots
    }

    @MainActor
    static func draw(_ dots: [CGRect], mode: Mode) -> (CGImage, Double) {
        // Time the drawing callback separately from bitmap export and readback.
        var callbackSeconds = 0.0
        let canvas = Canvas { context, _ in
            let start = CACurrentMediaTime()
            defer { callbackSeconds += CACurrentMediaTime() - start }
            switch mode {
            case .individual:
                for dot in dots {
                    context.fill(Path(ellipseIn: dot), with: .color(.white))
                }
            case .batched:
                var path = Path()
                for (i, dot) in dots.enumerated() {
                    path.addEllipse(in: dot)
                    if i % 256 == 255 {
                        context.fill(path, with: .color(.white))
                        path = Path()
                    }
                }
                context.fill(path, with: .color(.white))
            }
        }.frame(width: CGFloat(width), height: CGFloat(height))
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("No Canvas output") }
        return (image, callbackSeconds)
    }

    @MainActor
    static func main() throws {
        let catalog = try Source.load(URL(fileURLWithPath: "Data/GCNS.bin"))
        print("sources,visible,mode,sample,projection_ms,callback_ms,total_ms")
        for count in [300_000, catalog.count] {
            for i in -warmups..<samples {
                for mode in i.isMultiple(of: 2) ? Mode.allCases : Mode.allCases.reversed() {
                    autoreleasepool {
                        let t0 = CACurrentMediaTime()
                        let dots = project(catalog.prefix(count), yaw: 0.6 + Float(i) * 0.003)
                        let t1 = CACurrentMediaTime()
                        let (image, callback) = draw(dots, mode: mode)
                        let data = image.dataProvider!.data!
                        let t2 = CACurrentMediaTime()
                        precondition(callback > 0 && image.width == width * 2 && image.height == height * 2)
                        if i >= 0 {
                            // Exclude validation from timing and reject a blank or solid export.
                            let bytes = UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data))
                            precondition(bytes.contains(0) && bytes.contains(where: { $0 > 100 }))
                            let timings = [t1 - t0, callback, t2 - t0].map { String($0 * 1000) }
                            print("\(count),\(dots.count),\(mode.rawValue),\(i)," + timings.joined(separator: ","))
                        }
                    }
                }
            }
        }
    }
}
