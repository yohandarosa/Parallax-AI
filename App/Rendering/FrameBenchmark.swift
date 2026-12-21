#if DEBUG
import Foundation
import ZeroKitCore

/// The canvas publishes metrics after encoding. Read them on the next scene build.
final class FrameBenchmark {
    struct Scene {
        let count: Int
        let glass: Bool
    }

    private let scenes: [Scene]
    private var submitted = 0
    private var previousTime: TimeInterval?
    private var durations = [Double]()
    private var intervals = [Double]()
    private var draws = [Int]()
    private(set) var results = [String]()

    let originalCount: Int
    var current: Scene? { results.count < scenes.count ? scenes[results.count] : nil }

    init(count: Int, limits: [Int]) {
        originalCount = count
        scenes = limits.reversed().map { Scene(count: $0, glass: true) }
            + [Scene(count: limits[0], glass: false)]
    }

    func sample(_ metrics: PerfMetrics, now: TimeInterval) {
        defer { previousTime = now }
        guard let scene = current, let previousTime, metrics.wasSubmitted else { return }
        submitted += 1
        guard submitted > 30 else { return }
        durations.append(metrics.cpuEncodeMs)
        intervals.append((now - previousTime) * 1000)
        draws.append(metrics.drawCalls)
        guard durations.count == 120 else { return }

        durations.sort()
        intervals.sort()
        draws.sort()
        func median(_ values: [Double]) -> Double { (values[59] + values[60]) / 2 }
        let name = String(scene.count) + (scene.glass ? " glass" : " flat")
        let row = String(format: "%.3f   %.3f   %.1f   %d",
                         median(durations), durations[113], median(intervals), draws[59])
        results.append(name + "    " + row)
        submitted = 0
        durations.removeAll(keepingCapacity: true)
        intervals.removeAll(keepingCapacity: true)
        draws.removeAll(keepingCapacity: true)
    }
}
#endif
