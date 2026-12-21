import Foundation
import simd

/// Display parameters only. No radius, temperature or activity is inferred.
struct StellarProfile {
    let tint: SIMD3<Float>
    let basis: String
    let seed: SIMD3<Float>
    let compact: Bool

    static func family(_ spectrum: String) -> Character? {
        guard !spectrum.contains("?"), !spectrum.contains("+"), !spectrum.contains("/"),
              !spectrum.contains("-") else { return nil }
        let text = spectrum.hasPrefix("sd") ? spectrum.dropFirst(2)
            : spectrum.dropFirst(spectrum.hasPrefix("d") ? 1 : 0)
        guard let first = text.first, let second = text.dropFirst().first else { return nil }
        if first == "D" && "ABOQZCX".contains(second) { return first }
        return "OBAFGKM".contains(first) && second.isNumber ? first : nil
    }

    init?(star: Source, object: SimbadObject?) {
        if let code = object?.code, ["G","X","NIR","IR","Sy?","XB*","HXB"].contains(code) { return nil }
        let type = Self.family(object?.spectrum ?? "")
        compact = type == "D" || object?.code == "WD*"
        let palette: [Character:SIMD3<Float>] = [
            "M":[1,0.31,0.115], "K":[1,0.52,0.175], "G":[1,0.74,0.36],
            "F":[1,0.89,0.69], "A":[0.76,0.875,1], "B":[0.445,0.675,1],
            "O":[0.385,0.56,1]
        ]
        if let type, let color = palette[type] {
            basis = "TYPE " + String(type)
            tint = color
        } else if star.bp.isFinite && star.rp.isFinite {
            let c = star.bp-star.rp
            let white = SIMD3<Float>(1,0.94,0.85)
            let blue = SIMD3<Float>(0.51,0.73,1)
            let red = SIMD3<Float>(1,0.29,0.105)
            tint = c < 0.7 ? blue+(white-blue)*max(0,(c+0.4)/1.1) : white+(red-white)*min(1,(c-0.7)/2.7)
            basis = "BP−RP"
        } else {
            basis = "NEUTRAL"
            tint = [1,1,1]
        }
        // Repeatable visual variation from the catalogue key, independent of frame rate.
        var x = star.id &* 0x9E3779B97F4A7C15
        x ^= x >> 31
        seed = [Float(x & 65535),Float((x >> 16) & 65535),Float((x >> 32) & 65535)]/1024
    }
}

struct SpectralStop {
    let index: Int
    let type: String
    let family: Character

    static func tour(stars: [Source], simbad: SimbadIndex) -> [SpectralStop] {
        // Editorial order. Titles, spectral types and positions come from the databases.
        let keys: [UInt64] = [5853498713190525696,5164707970261890560,1534011998572555776,
                              3288921720025503360,3662636823132300032,4254395871029677952,
                              2947050466531873024]
        let wanted = Set(keys)
        var found = [UInt64:Int]()
        for (i,s) in stars.enumerated() where wanted.contains(s.id) { found[s.id] = i }
        return keys.compactMap { id in
            guard let index = found[id],let object = simbad[id],
                  let family = StellarProfile.family(object.spectrum) else { return nil }
            return SpectralStop(index:index,type:object.spectrum,family:family)
        }
    }
}
