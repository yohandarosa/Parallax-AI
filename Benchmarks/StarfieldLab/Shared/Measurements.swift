import Foundation
import QuartzCore

struct Sample {
    let elapsed: Double
    let callbackMS: Double
}

struct Pass {
    let renderer: Renderer
    let samples: [Sample]

    var rate: Double { Double(samples.count) / Recorder.duration }
    var p95: Double? {
        let intervals = zip(samples, samples.dropFirst()).map { ($1.elapsed - $0.elapsed) * 1000 }.sorted()
        guard !intervals.isEmpty else { return nil }
        return intervals[Int(ceil(Double(intervals.count) * 0.95)) - 1]
    }
}

// Read by SwiftUI and written by the rendering callback. Never publish state during a draw.
final class Recorder: @unchecked Sendable {
    static let warmup = 1.5
    static let duration = 6.0
    let start = CACurrentMediaTime()
    private let lock = NSLock()
    private var samples = [Sample]()
    private var lastTick = -Double.infinity
    private var recent = [Double]()

    func record(tick: Double, began: Double) {
        let now = CACurrentMediaTime()
        lock.lock()
        defer { lock.unlock() }
        guard tick > lastTick else { return }
        lastTick = tick
        recent.removeAll { $0 < now - 1 }
        recent.append(now)
        let elapsed = now - start - Self.warmup
        guard elapsed >= 0, elapsed < Self.duration else { return }
        samples.append(Sample(elapsed: elapsed, callbackMS: (now - began) * 1000))
    }

    func snapshot() -> (rate: Int, samples: [Sample]) {
        lock.lock()
        defer { lock.unlock() }
        return (recent.count, samples)
    }

    static func save(_ passes: [Pass], size: CGSize, scale: CGFloat) throws -> URL {
        let url = URL.cachesDirectory.appendingPathComponent("StarfieldLab-\(UUID().uuidString).csv")
        var csv = "pass,mode,sources,width,height,scale,duration_s,elapsed_s,callback_ms\n"
        for (i, pass) in passes.enumerated() {
            let prefix = "\(i+1),\(pass.renderer.rawValue),300000,\(size.width),\(size.height),\(scale),\(duration)"
            for sample in pass.samples {
                csv += "\(prefix),\(sample.elapsed),\(sample.callbackMS)\n"
            }
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
