import Foundation
import simd

@main
struct CheckSession {
    static func main() throws {
        func data(_ name:String) -> URL { URL(fileURLWithPath:"Data/"+name) }
        let stars = try Source.load(data("GCNS.bin"))
        let radii = try StellarRadii(data("Radii.bin"),count:stars.count)
        let db = try PlanetCatalog(data("Planets.json"),stars:stars)
        let simbad = try SimbadIndex(data("SIMBAD.bin"))
        let guide = Guide(stars:stars,clusters:[],stops:SpectralStop.tour(stars:stars,simbad:simbad))
        let model = try GuideModel(data("Parallax.g8"))
        let startTime = Date()
        let index = DiscoveryIndex(stars:stars,radii:radii,simbad:simbad,planets:db)
        precondition(index.rows.count == 331312 && index.rows.allSatisfy{ $0.features.sum().isFinite })
        let buildTime = Date().timeIntervalSince(startTime)
        let timer = Date()
        var visitor = SessionGuide()
        precondition(visitor.focus == .planets && visitor.seeksHosts)
        precondition(SessionGuide.restore(nil).focus == .planets)
        visitor.stars = [0]
        let last = stars.count-1
        let search = index.search(from:0,session:visitor,pivot:last)
        let scans = Date().timeIntervalSince(timer)
        print("Index",index.rows.count,"in",buildTime,"s, full search",scans,"s")
        precondition(search.eligible == 331311 && search.discovery == last)
        let opts = search.options
        precondition(Set(opts.map(\.index)).count == opts.count && opts.count <= 16)
        let logits = try model.scores(opts.map { GuideFeatures.star(stars[0],stars[$0.index],$0,nil) })
        func top(_ visitor: SessionGuide,_ explore: Int? = nil) -> StarPlan {
            visitor.rankStars(opts,scores:logits,from:0,catalog:stars,radii:radii,simbad:simbad,
                planets:db,canShowSurface:true,index:index,explore:explore)[0]
        }
        let cold = top(visitor)
        print("Cold",cold.topic.rawValue,cold.destination.index,"candidates",opts.map(\.index))
        precondition(cold.topic == .planets && db.byStar[cold.destination.index] != nil)
        // The current star is an anchor, even when it is itself a high-ranking host.
        let trappist = db.starIndices[db.trappist]
        let next = index.search(from:trappist,session:visitor,pivot:trappist)
        precondition(!next.options.contains { $0.index == trappist })
        let fromHost = visitor.rankStars(next.options,scores:nil,from:trappist,catalog:stars,
            radii:radii,simbad:simbad,planets:db,canShowSurface:true,index:index)
        precondition(fromHost.first?.topic == .planets)
        print("OK Planets default and departure from TRAPPIST-1")
        visitor.focus = .adaptive
        precondition(top(visitor,last).destination.index == last)
        let host = opts.first { db.byStar[$0.index] != nil }!.index
        let hx = index.rows[host].features
        let x = SIMD8<Double>(hx)
        let value = visitor.policy.score(x)
        for _ in 0..<5 { visitor.record(.planets,features:hx) }
        precondition(visitor.policy.score(x) > value)
        var restored = SessionGuide.restore(visitor.memory)
        precondition(restored.focus == .planets)
        restored.focus = .adaptive
        precondition(restored.policy.updates == 5 && restored.feedback == 5 && restored.stars.isEmpty)
        precondition(abs(restored.policy.score(x)-visitor.policy.score(x)) < 0.00001)
        let warm = top(restored)
        print("Learned",warm.topic.rawValue,warm.destination.index)
        precondition(db.byStar[warm.destination.index] != nil && warm.topic == .planets)
        for _ in 0..<12 { visitor.record(.planets,accepted:false,features:hx) }
        let skipped = top(visitor)
        print("After repeated quick exits",skipped.topic.rawValue,skipped.destination.index)
        precondition(visitor.policy.score(x) < value && skipped.topic != .planets)
        precondition(skipped.destination.index != warm.destination.index)
        var preferLight = SessionGuide()
        preferLight.focus = .adaptive
        let color = opts.first { $0.kind == .color }!
        for _ in 0..<4 { preferLight.record(.light,features:index.rows[color.index].features) }
        let light = top(preferLight)
        print("After color interactions",light.topic.rawValue,light.destination.index)
        precondition(light.topic == .light && light.destination.index != warm.destination.index)
        precondition(SessionGuide.restore(Data([1,2,3])).feedback == 0)
        visitor = SessionGuide()
        for j in [1,310,8703,125000,last] {
            var available = SessionGuide()
            available.stars = Set(stars.indices)
            available.stars.remove(j)
            let only = index.search(from:0,session:available,pivot:0)
            precondition(only.eligible == 1 && only.options.map(\.index) == [j])
        }
        var anchor = 0
        var route = [Int]()
        for n in 0..<12 {
            visitor.stars.insert(anchor)
            let scan = index.search(from:anchor,session:visitor,pivot:10000*n)
            let scores = try model.scores(scan.options.map { GuideFeatures.star(stars[anchor],stars[$0.index],$0,nil) })
            let plan = visitor.rankStars(scan.options,scores:scores,from:anchor,catalog:stars,radii:radii,simbad:simbad,
                planets:db,canShowSurface:true,index:index)[0]
            precondition(!visitor.stars.contains(plan.destination.index))
            visitor.lastTopics = Array((visitor.lastTopics+[plan.topic]).suffix(3))
            anchor = plan.destination.index
            route.append(anchor)
        }
        print("Autoplay",route)
        precondition(visitor.feedback == 0 && visitor.policy.updates == 0 && route.contains(where:{ $0 >= 8703 }))
        var state = SessionGuide()
        let catalog = Set(db.starIndices)
        func plans(_ i: Int, surface: Bool = true) throws -> [StarPlan] {
            let options = guide.options(at:i,limit:8703,visited:state.stars,previous:nil,
                spectrum:simbad[stars[i].id]?.spectrum ?? "",hosts:state.seeksHosts ? catalog : [])
            let scores = try model.scores(options.map { GuideFeatures.star(stars[i],stars[$0.index],$0,nil) })
            return state.rankStars(options,scores:scores,from:i,catalog:stars,radii:radii,
                simbad:simbad,planets:db,canShowSurface:surface)
        }
        state.focus = .adaptive
        let baseline = try plans(0)
        precondition(baseline.count > 1)
        for focus in Interest.allCases {
            state.focus = focus
            let ranked = try plans(0)
            let first = ranked[0], j = first.destination.index
            print(focus.rawValue,"→",simbad[stars[j].id]?.title ?? String(j),first.topic.rawValue,first.shot.rawValue)
            if focus == .planets { precondition(db.byStar[j] != nil && first.topic == .planets) }
            if focus == .distance { precondition(first.shot == .pair && first.topic == .distance) }
            if focus == .light { precondition(first.shot == .arc && first.topic == .light) }
            if focus == .size { precondition(first.topic == .size && radii[j] != nil) }
            for plan in ranked where plan.shot == .pair {
                let b = stars[plan.destination.index]
                let cam = plan.framing(Camera(),from:stars[0],to:b)
                for w: Float in [320,390,430] {
                    let f = cam.frame(width:w,height:w*2,scale:1)
                    for star in [stars[0],b] {
                        guard let point = f.project(star) else { preconditionFailure("Behind camera") }
                        precondition(point.x>20 && point.x<w-20 && point.y>w*0.49 && point.y<w*1.35)
                    }
                }
            }
        }
        state = SessionGuide()
        state.stars.formUnion(0..<80)
        let fresh = try plans(80,surface:false)
        precondition(!fresh.isEmpty && fresh.allSatisfy { !state.stars.contains($0.destination.index) && $0.shot == .pair })
        state = SessionGuide()
        state.focus = .adaptive
        let first = baseline[0]
        for _ in 0..<4 {
            state.record(first.topic,accepted:false)
            state.record(.planets)
            state.prefer(.pair)
        }
        let learned = try plans(0)
        precondition(learned[0].shot == .pair && learned[0].topic == .planets && state.feedback == 12)
        print("After feedback",learned[0].topic.rawValue,learned[0].shot.rawValue)
        let start = db.hosts[db.trappist].planets[db.hosts[db.trappist].featured]
        let options = db.candidates().filter{$0.system != db.trappist}.map { db.hosts[$0.system].planets[$0.planet] }
        let actions = WorldAction.choices(start,options,nil)
        let scores = try model.scores(actions.map(\.tokens))
        precondition(actions.count == options.count*2)
        precondition(WorldAction.choices(start,db.hosts[0].planets,nil).isEmpty)
        for focus in [Interest.size,.light] {
            state = SessionGuide()
            state.focus = focus
            for _ in options {
                let choice = state.worldChoice(actions,scores:scores,options:options,distances:[])!
                let planet = options[choice.slot]
                precondition(choice.topic == focus && !state.worlds.contains(planet.name))
                precondition(state.worldShot(planet,lens:choice.lens) == (focus == .size ? .portrait : .system))
                state.worlds.insert(planet.name)
            }
        }
        print("OK · session ranking, real LoRA inference, projections and world comparisons")
    }
}
