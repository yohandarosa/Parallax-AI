import Foundation
import simd

/// These choices are all the guide can issue. No generated text or coordinates.
enum Interest: String, Codable, CaseIterable {
    case adaptive = "Adaptive", distance = "Distance", light = "Light", size = "Size",
         spectrum = "Star types", planets = "Planets"

    var hint: String {
        switch self {
        case .adaptive: return "Learn from my choices on this device."
        case .distance: return "Show nearby stars together on the map."
        case .light: return "Compare color, brightness or incoming starlight."
        case .size: return "Compare measured or estimated radii."
        case .spectrum: return "Explore stars with known spectral types."
        case .planets: return "Find stars with cataloged exoplanets."
        }
    }
}

enum Shot: String, Codable {
    case pair = "Pair", portrait = "Portrait", arc = "Arc", system = "System"
}

struct StarPlan {
    let destination: Recommendation
    let topic: Interest
    let shot: Shot

    /// A side-on view keeps the actual source and destination on opposite sides
    /// of the optical axis. Keep the yaw change on the shorter arc.
    func framing(_ current: Camera, from: Source, to: Source) -> Camera {
        var c = current
        c.focus = from.position
        switch shot {
        case .pair:
            let delta = to.position-from.position
            let direction = atan2(delta.y,delta.x) - Float.pi/2
            c.yaw += atan2(sin(direction-c.yaw),cos(direction-c.yaw))
            c.focus += delta*0.5
            c.radius = max(0.06,simd_length(delta)*1.97)
            c.pitch = 0
        case .arc:
            c.yaw += 0.52
            c.pitch = 0.26
            c.radius = max(0.42,destination.radius)
        case .portrait, .system:
            c.pitch = -0.08
            c.radius = 0.55
        }
        return c
    }
}

struct WorldAction {
    let slot: Int
    let lens: Lens
    let tokens: [Int]
    var topic: Interest { lens == .radius ? .size : .light }

    static func choices(_ from: Planet, _ options: [Planet], _ previous: Lens?) -> [Self] {
        options.enumerated().flatMap { slot,p in
            Lens.allCases.compactMap { lens -> Self? in
                guard let tokens = GuideFeatures.planet(from,p,lens,previous) else { return nil }
                return Self(slot:slot,lens:lens,tokens:tokens)
            }
        }
    }
}

/// Shared, regularized LinUCB. Missing measurements contribute zero to the
/// feature vector only. They are never substituted into a readout or comparison.
struct DiscoveryPolicy: Codable {
    typealias Vector = SIMD8<Double>
    private var inverse = (0..<8).map { i -> Vector in
        var row = Vector.zero
        row[i] = 1
        return row
    }
    private var rewards = Vector.zero
    private(set) var updates = 0

    var valid: Bool { inverse.count == 8 && updates >= 0 }
    func project(_ x: Vector) -> Vector {
        var result = Vector.zero
        for i in 0..<8 { result[i] = (inverse[i]*x).sum() }
        return result
    }
    var weights: Vector { project(rewards) }

    mutating func learn(_ x: Vector, reward: Double) {
        let v = project(x)
        // Sherman–Morrison updates the inverse in place after a single interaction.
        let denominator = 1 + (x*v).sum()
        for i in 0..<8 { inverse[i] -= v*(v[i]/denominator) }
        rewards += x*reward
        updates += 1
    }

    func score(_ x: Vector) -> Double {
        let v = project(x)
        return (v*rewards).sum() + 0.18*sqrt(max(0,(x*v).sum()))
    }
}

/// One row per GCNS source, in catalog order. No dependency on the Metal draw range.
struct DiscoveryIndex {
    struct Row {
        let features: SIMD8<Float>
        let color, absolute: Float
        let family: UInt8
        var rarity: Float = 0
    }
    let rows: [Row]
    let stars: [Source]
    let simbad: SimbadIndex

    static func row(_ i: Int, stars: [Source], radii: StellarRadii, simbad: SimbadIndex, planets: PlanetCatalog) -> Row {
        let s = stars[i], color = s.bp-s.rp, absolute = s.g - 5*log10(s.pc/10)
        let radius = radii[i]
        let n = planets.byStar[i].map { planets.hosts[$0].planets.count } ?? 0
        let family = StellarProfile.family(simbad[s.id]?.spectrum ?? "")?.asciiValue ?? 0
        func bounded(_ x: Float) -> Float { x.isFinite ? min(1,max(-1,x)) : 0 }
        let features: SIMD8<Float> = [n > 0 ? 1 : 0, bounded(Float(n)/5), bounded((color-2)/2),
            bounded((10-absolute)/10), radius.map { bounded(Float(log2($0))/3) } ?? 0,
            radius == nil ? 0 : 0.5, family == 0 ? 0 : 0.5, bounded(1-s.pc/100)]
        return Row(features:features,color:color,absolute:absolute,family:family)
    }

    init(stars: [Source], radii: StellarRadii, simbad: SimbadIndex, planets: PlanetCatalog) {
        self.stars = stars
        self.simbad = simbad
        var values = [Row](), frequencies = [Int:Int]()
        values.reserveCapacity(stars.count)
        // Density in the observed color–magnitude diagram, not a physical classification.
        func bin(_ r: Row) -> Int? {
            guard r.color.isFinite && r.absolute.isFinite else { return nil }
            let c = Int(floor(min(10,max(-5,r.color))*4))
            return c*100+Int(floor(min(40,max(-30,r.absolute))))
        }
        for i in stars.indices {
            let r = Self.row(i,stars:stars,radii:radii,simbad:simbad,planets:planets)
            if let b = bin(r) { frequencies[b,default:0] += 1 }
            values.append(r)
        }
        for i in values.indices {
            if let b = bin(values[i]), let count = frequencies[b] {
                values[i].rarity = 1/sqrt(Float(count))
            }
        }
        rows = values
    }

    struct Search {
        var eligible = 0
        var options = [Recommendation]()
        var discovery: Int?
    }

    func search(from origin: Int, session: SessionGuide, pivot: Int) -> Search {
        let a = rows[origin], star = stars[origin]
        let w = SIMD8<Float>(session.policy.weights)
        var best = [Float](repeating:-.infinity,count:10)
        var picks = [Int](repeating:-1,count:10)
        var result = Search()
        // Rotating the scan gives every unvisited row a chance, including sources
        // without photometry. Keep all other lanes competitive across the full sky.
        for offset in rows.indices {
            if offset & 4095 == 0 && Task.isCancelled { return Search() }
            let i = (pivot+offset)%rows.count
            if i == origin || session.stars.contains(i) { continue }
            result.eligible += 1
            if result.discovery == nil { result.discovery = i }
            let b = rows[i], s = stars[i]
            let d2 = simd_distance_squared(s.position,star.position)
            let affinity = (w*b.features).sum()
            func offer(_ lane: Int,_ score: Float) {
                if score > best[lane] { best[lane] = score; picks[lane] = i }
            }
            offer(0,-d2)
            if b.features[0] > 0 {
                offer(1,-d2)
                offer(2,b.features[1]+affinity)
            }
            let dc = abs(a.color-b.color), dg = (a.absolute-b.absolute)/4
            if dc.isFinite && dg.isFinite { offer(3,-(dc*dc+dg*dg)) }
            if d2 <= 25 && s.g.isFinite { offer(4,-s.g) }
            if dc.isFinite { offer(5,min(dc,5)+affinity*0.25) }
            if b.family != 0 && b.family != a.family { offer(6,affinity+b.rarity-0.002*sqrt(d2)) }
            if b.features[5] > 0 { offer(7,(a.features[5] > 0 ? abs(a.features[4]-b.features[4]) : abs(b.features[4]))+affinity) }
            if b.rarity > 0 { offer(8,b.rarity+affinity*0.2) }
            offer(9,affinity)
        }
        if let random = result.discovery { picks.append(random) }
        var unique = Set<Int>()
        for (lane,i) in picks.enumerated() where i >= 0 && unique.insert(i).inserted {
            let d = simd_distance(star.position,stars[i].position)
            let kind: Recommendation.Kind
            let metric: Float
            switch lane {
            case 3: kind = .twin; metric = -best[3]
            case 4: kind = .bright; metric = stars[i].g
            case 5: kind = .color; metric = abs(a.color-rows[i].color)
            case 6: kind = .spectral; metric = d
            default: kind = .neighbor; metric = d
            }
            let spectrum = kind == .spectral ? simbad[stars[i].id]?.spectrum ?? "" : ""
            result.options.append(Recommendation(kind:kind,index:i,distance:d,metric:metric,spectrum:spectrum))
        }
        return result
    }
}

/// Persist only aggregate topic, camera and object preferences.
struct SessionGuide: Codable {
    private enum CodingKeys: String, CodingKey { case interests, views, feedback, policy }
    private(set) var policy = DiscoveryPolicy()
    var lastTopics = [Interest]()
    var memory: Data? { try? JSONEncoder().encode(self) }
    static func restore(_ data: Data?) -> Self {
        guard let data, let state = try? JSONDecoder().decode(Self.self,from:data),
              state.policy.valid else { return Self() }
        return state
    }

    private struct Evidence: Codable {
        var yes = 1.0, no = 1.0
        var affinity: Double { (yes-no)/(yes+no) }
        mutating func record(_ accepted: Bool, weight: Double = 1) {
            if accepted { yes += weight } else { no += weight }
        }
    }
    private var interests = [Interest:Evidence]()
    private var views = [Shot:Evidence]()
    private(set) var feedback = 0
    var focus = Interest.adaptive
    var stars = Set<Int>()
    var worlds = Set<String>()

    mutating func record(_ interest: Interest, accepted: Bool = true, features: SIMD8<Float>? = nil, strength: Double = 1) {
        if let features { policy.learn(SIMD8<Double>(features),reward:accepted ? strength : -strength) }
        interests[interest,default:Evidence()].record(accepted,weight:strength)
        feedback += 1
    }
    mutating func prefer(_ shot: Shot) {
        views[shot,default:Evidence()].record(true)
        feedback += 1
    }
    func affinity(_ topic: Interest) -> Double { interests[topic]?.affinity ?? 0 }
    func preference(_ topic: Interest) -> Double {
        (focus == topic ? 3.0 : 0) + 1.55*(interests[topic]?.affinity ?? 0)
    }
    private func view(_ shot: Shot) -> Double { views[shot]?.affinity ?? 0 }
    var seeksHosts: Bool { focus == .planets || (focus == .adaptive && preference(.planets) > 0) }

    /// Convert the model's logits to a bounded prior without treating them as probabilities.
    private func prior(_ scores: [Float]?, _ i: Int) -> Double {
        guard let scores, scores.indices.contains(i), let best = scores.max() else {
            return -0.09*Double(i)
        }
        return -tanh(Double(best-scores[i])*0.5)
    }

    func rankStars(_ options: [Recommendation], scores: [Float]?, from: Int,
                   catalog: [Source], radii: StellarRadii, simbad: SimbadIndex,
                   planets: PlanetCatalog, canShowSurface: Bool, spatial: Bool? = nil,
                   index: DiscoveryIndex? = nil, explore: Int? = nil) -> [StarPlan] {
        let a = catalog[from]
        let sourceType = simbad[a.id]?.spectrum ?? ""
        var result = [(StarPlan,Double)]()
        for (i,r) in options.enumerated() {
            let b = catalog[r.index]
            let object = simbad[b.id]
            let targetType = object?.spectrum ?? ""
            let hasHost = planets.byStar[r.index] != nil
            let canCompareSize = radii[from] != nil && radii[r.index] != nil
            let nearby = index == nil || r.distance <= 5
            var topics: [(Interest,Double)] = [(.distance, r.kind == .neighbor && nearby ? 0.46 : 0)]
            if (a.bp-a.rp).isFinite && (b.bp-b.rp).isFinite || (a.g.isFinite && b.g.isFinite) {
                topics.append((.light, r.kind == .bright || r.kind == .color ? 0.50 : r.kind == .twin ? 0.31 : 0.08))
            }
            if canCompareSize || (index != nil && radii[r.index] != nil) { topics.append((.size,r.kind == .twin ? 0.50 : 0.17)) }
            if (!sourceType.isEmpty || index != nil) && !targetType.isEmpty {
                topics.append((.spectrum,r.kind == .spectral ? 0.53 : 0.12))
            }
            if hasHost { topics.append((.planets,0.22)) }
            let shots: [Shot] = canShowSurface ? [.portrait,.arc,.pair] : [.pair]
            // Prefer a first encounter with enough data to tell a story. Keep
            // sparse rows eligible through the discovery lane and novelty.
            let known = object.map { $0.alias.isEmpty ? 0.10 : 0.26 } ?? 0
            let richness = index == nil ? 0 : known + (radii[r.index] != nil ? 0.1 : 0)
            let context = index.map { policy.score(SIMD8<Double>($0.rows[r.index].features)) } ?? 0
            let discover = explore == r.index && focus == .adaptive ? 10.0 : 0
            var best: (StarPlan,Double)?
            for (topic,relevance) in topics {
                let preferred: Shot = (spatial ?? (topic == .distance)) ? .pair :
                    (topic == .light || topic == .spectrum ? .arc : .portrait)
                for shot in shots {
                    let shotScore = (shot == preferred ? 0.24 : 0) + view(shot)
                    let alignment = focus == topic ? relevance * 2.4 : 0
                    let repeated = lastTopics.filter { $0 == topic }.count
                    let variety = focus == .adaptive ? 0.38*Double(repeated) : 0
                    let host = index != nil && topic == .planets ? (lastTopics.isEmpty ? 0.85 : 0.36) : 0.0
                    let base = prior(scores,i) + preference(topic) + alignment + relevance + shotScore
                    let score = base + context + discover + richness + host - variety
                    if best == nil || score > best!.1 {
                        best = (StarPlan(destination:r,topic:topic,shot:shot),score)
                    }
                }
            }
            if let best { result.append(best) }
        }
        return result.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func worldChoice(_ choices: [WorldAction], scores: [Float]?, options: [Planet],
                     distances: [Float]) -> WorldAction? {
        var best: WorldAction?, highest = -Double.infinity
        let closest = distances.min()
        for (i,c) in choices.enumerated() where options.indices.contains(c.slot) {
            let p = options[c.slot]
            let fresh = worlds.contains(p.name) ? -6.0 : 0
            let nearby = distances.indices.contains(c.slot) && distances[c.slot] == closest
            let score = fresh + prior(scores,i) + preference(c.topic) + (nearby ? preference(.distance) : 0)
            if score > highest { highest = score; best = c }
        }
        return best
    }

    func worldShot(_ planet: Planet, lens: Lens?) -> Shot {
        guard planet.orbital else { return .portrait }
        let close = view(.portrait) + (lens == .radius ? 0.24 : 0) + preference(.size)
        let wide = view(.system) + (lens == .flux ? 0.24 : 0) + preference(.light) + (focus == .planets ? 1 : 0)
        return close > wide ? .portrait : .system
    }
}
