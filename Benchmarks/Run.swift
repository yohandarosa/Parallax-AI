import Foundation
import simd

@main
struct CatalogBenchmark {
    // Consume every result so the optimizer cannot discard the measured work.
    static func measure(_ name: String, _ operation: (Int) throws -> Int) rethrows {
        var samples = [Double]()
        var checksum = 0
        for i in 0..<45 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = try operation(i)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            checksum &+= result
            if i >= 5 { samples.append(Double(elapsed) / 1e6) }
        }
        samples.sort()
        print(name, String(format: "median %.4f ms  p95 %.4f ms", (samples[19]+samples[20])/2, samples[37]),
              "checksum", checksum)
    }

    static func main() throws {
        func data(_ name: String) -> URL { URL(fileURLWithPath: "Data/" + name) }
        let stars = try Source.load(data("GCNS.bin"))
        let radii = try StellarRadii(data("Radii.bin"), count: stars.count)
        let planets = try PlanetCatalog(data("Planets.json"), stars: stars)
        let simbad = try SimbadIndex(data("SIMBAD.bin"))
        let model = try GuideModel(data("Parallax.g8"))
        func build() -> DiscoveryIndex {
            DiscoveryIndex(stars: stars, radii: radii, simbad: simbad, planets: planets)
        }
        let index = build()
        var session = SessionGuide()
        session.stars = [0]
        print("5 warmups + 40 timed trials per row, nearest-rank p95")
        print(stars.count, "sources,", stars.count * MemoryLayout<Source>.stride, "source bytes,",
              MemoryLayout<Frame>.stride, "camera bytes")
        measure("Index build + release") { i in
            let next = build()
            return next.rows.count + Int(next.rows[i].family)
        }
        let frame = Camera().frame(width: 402, height: 874, scale: 1)
        for count in [stars.prefix { $0.pc <= 10 }.count, stars.prefix { $0.pc <= 30 }.count, stars.count] {
            measure("CPU pick (\(count))") { i in
                frame.pick([Float(120 + i * 3), 390], stars: stars.prefix(count)) ?? -1
            }
        }
        func scan(_ i: Int) -> DiscoveryIndex.Search {
            index.search(from: 0, session: session, pivot: (i * 7919 + 1) % stars.count)
        }
        measure("Full search") { i in
            let result = scan(i)
            precondition(result.eligible == stars.count - 1)
            return result.options.reduce(0) { $0 &+ $1.index }
        }
        let options = scan(0).options
        let batch = options.map { GuideFeatures.star(stars[0], stars[$0.index], $0, nil) }
        try measure("Q8 inference (\(batch.count) actions)") { _ in
            let scores = try model.scores(batch)
            return Int(scores.reduce(0, +) * 1000)
        }
        try measure("Search + features + Q8 + session ranking") { i in
            let choices = scan(i).options
            let scores = try model.scores(choices.map { GuideFeatures.star(stars[0], stars[$0.index], $0, nil) })
            let plans = session.rankStars(choices, scores: scores, from: 0, catalog: stars,
                                          radii: radii, simbad: simbad, planets: planets,
                                          canShowSurface: true, index: index, explore: nil)
            return plans[0].destination.index
        }
    }
}
