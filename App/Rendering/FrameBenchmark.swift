#if DEBUG
import Foundation
import ZeroKitCore
import ZeroKitIOS

/// One sample belongs to one submission, even when GPU completion trails the CPU.
@MainActor
final class FrameBenchmark {
    enum Panel: String { case glass, flat, sky }
    struct Scene {
        let count: Int
        let panel: Panel
    }

    private final class Sample {
        let start: TimeInterval
        let views: Int
        var metrics = PerfMetrics()
        var step = 0.0
        var gpu: Double?

        init(start: TimeInterval, views: Int) {
            self.start = start
            self.views = views
        }
    }

    private let scenes: [Scene]
    private var samples = [[Sample]]()
    private var pending: Sample?
    private var warmups = 0
    private var skipped = 0
    private var drainStart: TimeInterval?
    private(set) var results = [String]()
    private(set) var status = ""
    let originalCount: Int

    var current: Scene? { running ? scenes[samples.count - 1] : nil }
    var running: Bool { results.isEmpty }

    init(count: Int, limits: [Int]) {
        originalCount = count
        scenes = limits.reversed().map { Scene(count: $0, panel: .glass) }
            + [Scene(count: limits[0], panel: .flat), Scene(count: limits[0], panel: .sky)]
        samples.append([])
    }

    func advance(_ canvas: ZeroKitIOSCanvasView, now: TimeInterval) {
        guard running else { return }
        // The canvas exposes CPU metrics on the next build. Ignore the pre-test frame.
        if let frame = pending {
            pending = nil
            let metrics = canvas.lastMetrics
            if !metrics.wasSubmitted {
                skipped += 1
            } else if warmups < 30 {
                warmups += 1
            } else {
                frame.metrics = metrics
                frame.step = (now - frame.start) * 1000
                let index = samples.count - 1
                samples[index].append(frame)
                if samples[index].count == 120 {
                    warmups = 0
                    if samples.count == scenes.count {
                        drainStart = now
                    } else {
                        samples.append([])
                    }
                }
            }
        }
        if let drainStart {
            canvas.compositor.onGpuCompleted = nil
            #if !targetEnvironment(simulator)
            // Keep rendering briefly if a callback is still in flight. Never block Metal.
            if now - drainStart < 0.5 && samples.contains(where: { $0.contains { $0.gpu == nil } }) { return }
            #endif
            finish()
            return
        }

        let frame = Sample(start: now, views: canvas.explorerViewCount)
        pending = frame
        #if !targetEnvironment(simulator)
        canvas.compositor.onGpuCompleted = { [weak frame] ms in
            DispatchQueue.main.async { frame?.gpu = ms }
        }
        #endif
    }

    private func finish() {
        var csv = "sources,panel,sample,views,draws,cpu_ms,gpu_ms,drawable_wait_ms,step_ms\n"
        for (scene, frames) in zip(scenes, samples) {
            for (i, frame) in frames.enumerated() {
                let m = frame.metrics
                let gpu = frame.gpu.map { String($0) } ?? ""
                csv += "\(scene.count),\(scene.panel.rawValue),\(i+1),\(frame.views),\(m.drawCalls),\(m.cpuEncodeMs),\(gpu),\(m.drawableWaitMs),\(frame.step)\n"
            }
            let cpu = frames.map { $0.metrics.cpuEncodeMs }.sorted()
            let gpu = frames.compactMap(\.gpu).sorted()
            let step = frames.map(\.step).sorted()
            let draws = frames.map { $0.metrics.drawCalls }.sorted()
            func ms(_ v: Double) -> String { String(format: "%.3f",v) }
            let gpu95 = gpu.count == 120 ? ms(gpu[113]) : "—"
            let name = "\(scene.count) \(scene.panel.rawValue)"
            results.append("\(name)   \(draws[59]) draws")
            results.append("\(ms((cpu[59]+cpu[60])/2))   \(ms(cpu[113]))   \(gpu95)   \(ms(step[113]))")
        }
        let peak = samples.flatMap { $0 }.map(\.views).max() ?? 0
        status = "Peak views in explorer: \(peak)   ·   Skipped: \(skipped)"
        let file = URL.cachesDirectory.appendingPathComponent("ParallaxAI-frames.csv")
        do {
            try csv.write(to: file, atomically: true, encoding: .utf8)
            print("Frame benchmark · \(status) · \(file.path)")
        } catch {
            status += "   ·   CSV export failed"
            print(error)
        }
    }
}
#endif
