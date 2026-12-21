import Foundation

/// Fixed eight-token contexts. The model scores each eligible action independently.
enum Lens: String, Codable, CaseIterable {
    case radius, flux
    var word: Int { self == .radius ? 12425 : 2214 }
}
enum GuideFeatures {
    // FunctionGemma tokens ▁same, ▁close, ▁small, ▁medium, ▁large, ▁far.
    static let levels = [1638,3107,1944,7860,2455,2793]
    static func level(_ x: Double, _ cuts: [Double]) -> Int {
        x.isFinite ? levels[cuts.firstIndex(where:{ x < $0 }) ?? 5] : 7293
    }
    static func planet(_ from: Planet, _ to: Planet, _ lens: Lens, _ previous: Lens?) -> [Int]? {
        guard let r = from.radius, let f = from.flux, let s = to.radius, let g = to.flux,
              min(r,f,s,g)>0 else { return nil }
        let size = level(abs(log(s/r)),[0.035,0.10,0.22,0.44,0.85])
        let light = level(abs(log(g/f)),[0.08,0.25,0.55,1.1,2.2])
        let earth = level(abs(log(s))+0.4*abs(log(g)),[0.12,0.24,0.45,0.85,1.6])
        return [2,1902,lens.word,size,light,earth,previous == lens ? 1774 : 861,2360]
    }

    static func star(_ from: Source, _ to: Source, _ option: Recommendation,
                     _ previous: Recommendation.Kind?) -> [Int] {
        let kind: Int
        let strength: Double
        switch option.kind {
        case .neighbor: kind = 3541; strength = Double(1/(0.18+option.distance))
        case .color: kind = 2258; strength = Double(min(3,option.metric)*0.63)
        case .bright: kind = 7804; strength = Double(max(0,(12-option.metric)/4))
        case .twin: kind = 3361; strength = Double(1.5/(1+10*option.metric))
        case .spectral: kind = 1722; strength = 1.99
        }
        let quality = level(strength,[0.3,0.7,1.1,1.45,1.85])
        let distance = level(Double(option.distance),[0.1,0.4,1,3,10])
        let delta = level(Double(abs(from.g-to.g)),[0.25,1,2,4,8])
        return [2,4381,kind,quality,distance,delta,previous == option.kind ? 1774 : 861,2360]
    }
}
