import Foundation
import CryptoKit

struct StellarRadii {
    private let radii: [Float]
    init(_ url: URL, count: Int) throws {
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count == count*4, SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() ==
            "1e60b06c0ef989575e4aec55fcf7b1c7202a04640d03512925fdd7c64440a4ae"
        else { throw CocoaError(.fileReadCorruptFile) }
        radii = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }
    subscript(_ index: Int) -> Double? {
        let x = radii[index]
        return x > 0 && x.isFinite ? Double(x) : nil
    }
}

struct Readout {
    let expert: Bool
    func size(_ ratio: Double?, star: Bool) -> String {
        guard let r = ratio, r.isFinite, r > 0 else { return "Size unknown" }
        let digits = expert ? (r < 0.1 ? 3 : 2) : (r < 0.1 ? 3 : r < 0.5 ? 2 : r < 3 ? 1 : 0)
        var number = String(format:"%.*f",digits,r)
        if !expert && digits > 0 {
            while number.last == "0" { number.removeLast() }
            if number.last == "." { number.removeLast() }
        }
        if r < 0.001 { number = "< 0.001" }
        return number + (star ? " × Sun" : " × Earth")
    }
    func solarDistance(_ pc: Float) -> String {
        let ly = pc.lightYears
        // A light-year is the distance light travels in one Julian year.
        let km = Double(ly) * 9_460_730_472_580.8
        let units: [(Double, String)] = [(1e12, "trillion"), (1e9, "billion"), (1e6, "million")]
        let (divisor, suffix) = units.first { km >= $0.0 } ?? (1, "")
        let amount = String(format: "%.*f", divisor == 1 ? 0 : expert ? 2 : 1, km / divisor)
        let metric = amount + (suffix.isEmpty ? "" : " " + suffix) + " km"
        let light = ly > 0 && ly < 0.001 ? "< 0.001 ly" : ly.decimal(expert || ly < 1 ? 3 : 2) + " ly"
        return "From Sun   " + light + "   ·   ≈ " + metric
    }

    func separation(_ pc: Float) -> String {
        let d = pc.lightYears
        if d < 0.001 { return "Less than 0.001 light-years apart" }
        return d.decimal(expert ? 4 : d < 0.1 ? 3 : d < 1 ? 2 : 1) + (expert ? " ly apart" : " light-years apart")
    }
    func distance(_ pc: Float) -> String {
        expert ? pc.lightYears.decimal(3)+" ly" : pc.lightYears.decimal(pc.lightYears < 10 ? 1 : 0)+" light-years"
    }
}

struct GuideTrace {
    var name = "Idle"
    var options = 0
    var milliseconds: Int?
    var result = ""
    var start: TimeInterval = 0
    mutating func begin(_ name: String, options: Int, now: TimeInterval) {
        self.name = name
        self.options = options
        start = now
        milliseconds = nil
        result = "Scoring…"
    }
    mutating func finish(_ result: String, now: TimeInterval) {
        milliseconds = Int(((now-start)*1000).rounded())
        self.result = result
    }
}
