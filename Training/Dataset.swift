import Foundation

private struct RNG: RandomNumberGenerator {
    var seed: UInt64 = 20261220
    mutating func next() -> UInt64 {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return seed ^ (seed >> 31)
    }
}
struct Action: Codable {
    let source, title, kind: String
    let tokens: [Int]
    let reward: Double
}
struct Case: Codable {
    let task, anchor, title, previous: String
    let options: [Action]
    let target, baseline: Int
}
@main
struct MakeDataset {
    static func main() throws {
        func file(_ path: String) -> URL { URL(fileURLWithPath:path) }
        let stars = try Source.load(file("Data/GCNS.bin"))
        let db = try PlanetCatalog(file("Data/Planets.json"),stars:stars)
        let simbad = try SimbadIndex(file("Data/SIMBAD.bin"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        var rng = RNG()
        // Entire Gaia IDs, both current and candidates, stay together across tasks.
        let reserved = Set(db.candidates().map { db.hosts[$0.system].id })
        func fold(_ key: UInt64) -> Int {
            if reserved.contains(String(key)) { return 2 }
            let digit = (key &* 11400714819323198485) >> 56
            return digit < 205 ? 0 : (digit < 230 ? 1:2)
        }
        for (split,tag) in ["train","valid","test"].enumerated() {
            var out = Data()
            var seen = Set<String>()
            let n = [4800,600,600][split]
            func emit(_ task: String,_ id: String,_ name: String,_ prev: String,
                      _ options: [Action], baseline: Int) throws -> Bool {
                guard options.count>1 else { return false }
                let key = [id,name,prev]+options.map { $0.title+$0.kind }.sorted()
                guard seen.insert(key.joined(separator:"|")).inserted else { return false }
                let best = options.indices.max { options[$0].reward < options[$1].reward }!
                let order = options.indices.shuffled(using:&rng)
                let sample = Case(task:task,anchor:id,title:name,previous:prev,
                                  options:order.map { options[$0] },target:order.firstIndex(of:best)!,
                                  baseline:order.firstIndex(of:baseline)!)
                out.append(try encoder.encode(sample))
                out.append(10)
                return true
            }
            let subset = stars.prefix(20000).filter { fold($0.id)==split }
            var types = Set<Character>(), stops = [SpectralStop]()
            for i in subset.indices {
                if let t = simbad[subset[i].id]?.spectrum,let f = StellarProfile.family(t),types.insert(f).inserted {
                    stops.append(SpectralStop(index:i,type:t,family:f))
                }
            }
            let guide = Guide(stars:subset,clusters:[],stops:stops)
            let history: [Recommendation.Kind?] = [nil,.neighbor,.color,.bright,.twin,.spectral]
            var done = 0
            for i in subset.indices.shuffled(using:&rng) {
                let s = subset[i], src = String(s.id)
                let spectrum = simbad[s.id]?.spectrum ?? ""
                for prev in history.shuffled(using:&rng).prefix(3) {
                    let choices = guide.options(at:i,limit:subset.count,visited:[i],previous:prev,spectrum:spectrum)
                    let options = choices.map { a -> Action in
                        let t = subset[a.index]
                        let novelty = a.kind == prev ? -2.5 : 0.0
                        let value: Double
                        switch a.kind {
                        case .neighbor: value = min(3,Double(1/(0.18+a.distance)))
                        case .bright: value = min(3,Double(max(0,(12-a.metric)/4)))
                        case .color: value = Double(min(3,a.metric)*0.63)
                        case .twin: value = Double(1.5/(1+10*a.metric))
                        case .spectral: value = 1.65
                        }
                        let contrast = abs(s.g-t.g)
                        let bonus = contrast.isFinite && contrast>4 && a.kind != .twin ? 0.25 : 0
                        return Action(source:String(t.id),title:String(t.id),kind:a.kind.rawValue,
                                      tokens:GuideFeatures.star(s,t,a,prev),
                                      reward:novelty+value+bonus-0.18*log1p(Double(a.distance)))
                    }
                    if try emit("star",src,src,prev?.rawValue ?? "none",options,baseline:0) { done += 1 }
                    if done == n { break }
                }
                if done == n { break }
            }
            precondition(done == n)
            let worlds = db.hosts.filter { fold(UInt64($0.id)!)==split }.flatMap { host in
                host.planets.filter { $0.radius != nil && $0.flux != nil && $0.orbital }.map { (host.id,$0) }
            }
            let small = worlds.filter { $0.1.radius!<3 && $0.1.flux!<15 }
            done = 0
            var attempts = 0
            while done<n {
                attempts += 1
                precondition(attempts<50000)
                let pool = small.count>9 && attempts%2==0 ? small : worlds
                let (src,p) = pool.randomElement(using:&rng)!
                let prev: Lens? = [nil,Lens.radius,Lens.flux].randomElement(using:&rng)!
                var used = Set([src]), options = [Action]()
                var nearest = 0, prior = Double.infinity
                for _ in 0..<32 {
                    let (id,q) = pool.randomElement(using:&rng)!
                    guard used.insert(id).inserted else { continue }
                    let dr = abs(log(q.radius!/p.radius!)),df = abs(log(q.flux!/p.flux!))
                    let earth = abs(log(q.radius!))+0.4*abs(log(q.flux!))
                    if earth<prior { prior = earth; nearest = options.count }
                    for lens in Lens.allCases {
                        let similar = lens == .radius ? dr/0.22 : df/0.55
                        let contrast = lens == .radius ? df/0.55 : dr/0.22
                        let score = 2*exp(-similar)+min(1.5,contrast)+0.4*exp(-earth)-(prev == lens ? 0.9:0)
                        options.append(Action(source:id,title:q.name,kind:lens.rawValue,
                                              tokens:GuideFeatures.planet(p,q,lens,prev)!,reward:score))
                    }
                    if options.count == 6 { break }
                }
                if options.count == 6, (try emit("planet",src,p.name,prev?.rawValue ?? "none",options,baseline:nearest)) { done += 1 }
            }
            try out.write(to:file(".build/gemma/"+tag+".jsonl"),options:.atomic)
            print(tag,seen.count,"cases,",worlds.count,"planets,",subset.count,"stars")
        }
    }
}
