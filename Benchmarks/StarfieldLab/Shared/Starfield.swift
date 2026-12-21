import SwiftUI

@main
struct StarfieldApp: App {
    private let field = Bundle.main.url(forResource: "GCNS", withExtension: "bin")
        .flatMap { try? Field(url: $0) }

    var body: some Scene {
        WindowGroup {
            if let field {
                Flight(field: field)
                    .preferredColorScheme(.dark)
            } else {
                Text("Unable to verify the Gaia catalog.")
            }
        }
    }
}

struct Flight: View {
    let field: Field
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale
    @State private var recorder = Recorder()
    @State private var passes = [Pass]()
    @State private var export: URL?
    @State private var session = UUID()

    // Reverse the order on the second sweep to reduce ordering bias.
    private let sequence = Renderer.allCases + Renderer.allCases.reversed()
    private var done: Bool { passes.count == sequence.count }
    private var mode: Renderer { sequence[min(passes.count, sequence.count - 1)] }
    private let accent = Color(red: 0.57, green: 0.89, blue: 1)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                TimelineView(.animation(paused: phase != .active || done)) { timeline in
                    let tick = CACurrentMediaTime()
                    let seconds = tick - recorder.start - Recorder.warmup
                    let pose = Field.pose(at: seconds, size: geo.size, scale: scale)
                    sky(pose, tick: timeline.date.timeIntervalSinceReferenceDate, mode: mode, log: recorder)
                }
                LinearGradient(colors: [.black.opacity(0.94), .black.opacity(0.83), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 244)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                VStack(alignment: .leading) {
                    Text("P A R A L L A X    /    L A B").font(.caption.bold()).foregroundStyle(accent)
                    Text("300,000 stars").font(.largeTitle.bold())
                    Text("Gaia EDR3   /   GCNS").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    if done {
                        report
                    } else {
                        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                            let time = CACurrentMediaTime() - recorder.start - Recorder.warmup
                            let rate = recorder.snapshot().rate
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(mode.rawValue).font(.headline)
                                    Spacer()
                                    Text("\(passes.count + 1) / \(sequence.count)").font(.caption.monospaced())
                                }
                                Text(time < 0 ? "Warming up" : "\(rate) updates/s")
                                    .font(.title.bold().monospacedDigit())
                                ProgressView(value: min(1, max(0, time / Recorder.duration))).tint(accent)
                                Text("Same flight  ·  6 seconds per pass").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(22).background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 24))
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, max(geo.safeAreaInsets.top, 60) + 16)
                .padding(.bottom, max(geo.safeAreaInsets.bottom, 34) + 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: session) {
                guard phase == .active else { return }
                while !done {
                    let log = Recorder()
                    recorder = log
                    do { try await Task.sleep(for: .seconds(Recorder.warmup + Recorder.duration)) }
                    catch { return }
                    guard !Task.isCancelled, phase == .active else { return }
                    passes.append(Pass(renderer: mode, samples: log.snapshot().samples))
                }
                do {
                    let url = try Recorder.save(passes, size: geo.size, scale: scale)
                    export = url
                    print("Starfield Lab results", url.path)
                } catch { print(error) }
            }
        }
        .ignoresSafeArea()
        .onChange(of: phase) { _, value in
            if !done && value == .active { restart() }
        }
    }

    private func restart() {
        export = nil
        passes.removeAll()
        session = UUID()
    }

    @ViewBuilder
    private func sky(_ pose: Frame, tick: Double, mode: Renderer, log: Recorder) -> some View {
        switch mode {
        case .canvas, .grouped:
            Canvas { context, _ in
                let start = CACurrentMediaTime()
                field.draw(pose, in: &context, grouped: mode == .grouped)
                log.record(tick: tick, began: start)
            }
        #if COMPARE
        case .metal:
            MetalSky(field: field, frame: pose, tick: tick, recorder: log)
        #endif
        }
    }

    #if COMPARE
    private var speedup: Double? {
        guard done, passes.allSatisfy({ !$0.samples.isEmpty }) else { return nil }
        func count(_ renderer: Renderer) -> Double {
            Double(passes.filter { $0.renderer == renderer }.reduce(0) { $0 + $1.samples.count })
        }
        // Each renderer gets the same total measurement time.
        return count(.metal) / max(count(.canvas), count(.grouped))
    }
    #endif

    private var report: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Flight report").font(.title2.bold())
            #if COMPARE
            if let speedup {
                Text(String(format: "%.2f×  Metal / fastest Canvas", speedup))
                    .font(.headline.monospacedDigit()).foregroundStyle(accent)
            }
            #endif
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Renderer").gridColumnAlignment(.leading)
                    Text("Updates/s")
                    Text("p95 gap")
                }.foregroundStyle(accent)
                ForEach(passes.indices, id: \.self) { i in
                    let pass = passes[i]
                    GridRow {
                        Text(pass.renderer.rawValue)
                        Text(String(format: "%.1f", pass.rate))
                        Text(pass.p95.map { String(format: "%.1f ms", $0) } ?? "—")
                    }
                }
            }.font(.caption.monospacedDigit())
            Text("Counts completed drawing callbacks. Displayed frames may differ.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Run again", action: restart).buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                Spacer()
                if let export { ShareLink("Share CSV", item: export).tint(accent) }
            }
        }
        .padding(22).background(.black.opacity(0.93), in: RoundedRectangle(cornerRadius: 24))
    }
}
