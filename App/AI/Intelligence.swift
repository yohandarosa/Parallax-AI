import Foundation
import FoundationModels

enum Intelligence {
    static func choose(star: Source, spectrum: String, options: [Recommendation], previous: Recommendation.Kind?) async -> (slot: Int, compare: Bool)? {
        guard #available(iOS 26.0, *), options.count > 1,
              SystemLanguageModel.default.availability == .available else { return nil }
        let session = LanguageModelSession(instructions: """
        Curate a stellar tour. Choose one supplied destination. Prefer variety over repeating the last action.
        Neighbor gives separation in pc, including distant discoveries, color maximizes the BP-RP difference, bright minimizes
        apparent G locally, twin minimizes squared color plus scaled absolute magnitude differences.
        The spectral action visits a different measured spectral family. Prefer it when introducing a new family.
        Prefer exceptionally close neighbors, large color contrasts, low G, or tight twin matches.
        Choose comparison for color or brightness, spatial for a neighbor. Use only offered slots.
        """)
        let slots = options.indices.map { "slot\($0)" }
        let prompt = options.enumerated().map { i,r in
            "\(slots[i]) \(r.kind.rawValue) distancePc=\(r.distance) metric=\(r.metric) spectrum=\(r.spectrum)"
        }.joined(separator:"\n")
        do {
            let plan = DynamicGenerationSchema(name:"Exploration",properties:[
                .init(name:"destination",schema:.init(name:"Slot",anyOf:Array(slots.prefix(options.count)))),
                .init(name:"layout",schema:.init(name:"Panel",anyOf:["spatial","comparison"]))
            ])
            let answer = try await session.respond(to:
                "Current spectrum: \(spectrum). Current distance from Sun: \(star.pc) pc. Last action: \(previous?.rawValue ?? "none").\n"+prompt,
                schema: try GenerationSchema(root:plan,dependencies:[]))
            let chosen = try answer.content.value(String.self,forProperty:"destination")
            let panel = try answer.content.value(String.self,forProperty:"layout")
            guard let slot = slots.firstIndex(of: chosen), options.indices.contains(slot) else { return nil }
            return (slot,panel == "comparison")
        } catch {
            #if GUIDE_BENCH
            print("Foundation Models",error)
            #endif
            return nil
        }
    }
}

extension Intelligence {
    /// The model only chooses which real system to visit next, never the displayed data.
    static func nextWorld(from planet: Planet, options: [Planet]) async -> Int? {
        guard #available(iOS 26.0,*), options.count > 1,
              SystemLanguageModel.default.availability == .available else { return nil }
        let session = LanguageModelSession(instructions:"""
        Plan a comparison of confirmed exoplanets. Choose a slot to explore next.
        Compare radius and incident flux in Earth units. Prefer a similar radius with a
        different flux, or similar flux with a different radius. Do not infer habitability.
        """)
        func info(_ p: Planet) -> String {
            "radius=\(p.radius.map { String($0) } ?? "unknown") flux=\(p.flux.map { String($0) } ?? "unknown")"
        }
        let slots = options.indices.map { "slot\($0)" }
        let candidates = options.indices.map { slots[$0]+" "+info(options[$0]) }.joined(separator:"\n")
        do {
            let plan = DynamicGenerationSchema(name:"PlanetVisit",properties:[
                .init(name:"next",schema:.init(name:"Destination",anyOf:slots))
            ])
            let answer = try await session.respond(to:"Current "+info(planet)+"\n"+candidates,
                schema:try GenerationSchema(root:plan,dependencies:[]))
            return slots.firstIndex(of:try answer.content.value(String.self,forProperty:"next"))
        } catch {
            #if GUIDE_BENCH
            print("Foundation Models",error)
            #endif
            return nil
        }
    }
}

enum GuideEngine: String {
    case parallax = "PARALLAX AI · LoRA"
    case apple = "APPLE INTELLIGENCE"
    case rules = "LOCAL RULES"

    var next: Self {
        switch self {
        case .parallax: return .apple
        case .apple: return .rules
        case .rules: return .parallax
        }
    }

}
