import Foundation
import FoundationModels
import simd

private struct Example: Decodable {
    struct Option: Decodable {
        let source, title, kind: String
        let tokens: [Int]
    }
    let task, anchor, title, previous: String
    let options: [Option]
    let target, baseline: Int
}

@main
struct Compare {
    static func main() async throws {
        guard SystemLanguageModel.default.availability == .available else {
            print("Apple model unavailable",SystemLanguageModel.default.availability)
            exit(2)
        }
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
        func url(_ name:String) -> URL { root.appendingPathComponent(name) }
        var report = ""
        let stars = try Source.load(url("Data/GCNS.bin"))
        let db = try PlanetCatalog(url("Data/Planets.json"),stars:stars)
        let simbad = try SimbadIndex(url("Data/SIMBAD.bin"))
        let model = try GuideModel(url("Data/Parallax.g8"))
        let index = Dictionary(uniqueKeysWithValues:stars.indices.map { (String(stars[$0].id),$0) })
        let planets = Dictionary(uniqueKeysWithValues:db.hosts.flatMap { $0.planets }.map { ($0.name,$0) })
        let lines = try String(contentsOf:url(".build/gemma/test.jsonl"),encoding:.utf8).split(separator:"\n")
        // Evaluate destination only. Use fixed, regularly spaced indices in each half.
        for task in ["star","planet"] {
            var apple=0, replies=0, gemma=0, rules=0, times=[Double](), local=[Double]()
            for i in stride(from:task == "star" ? 0 : 600,to:task == "star" ? 600 : 1200,by:30) {
                let r = try JSONDecoder().decode(Example.self,from:Data(lines[i].utf8))
                precondition(r.task == task)
                let target = r.options[r.target].source
                let t=Date()
                let scores=try model.scores(r.options.map(\.tokens))
                local.append(-t.timeIntervalSinceNow*1000)
                let j=scores.indices.max { scores[$0] < scores[$1] }!
                if r.options[j].source == target { gemma += 1 }
                if r.options[r.baseline].source == target { rules += 1 }
                let selected: String?
                let start=Date()
                if task == "star" {
                    let s=stars[index[r.anchor]!]
                    let previous=Recommendation.Kind(rawValue:r.previous)
                    let choices=r.options.map { a -> Recommendation in
                        let k=Recommendation.Kind(rawValue:a.kind)!
                        let idx=index[a.source]!, b=stars[idx]
                        let d=simd_distance(s.position,b.position)
                        let delta=(b.bp-b.rp)-(s.bp-s.rp)
                        let diff=b.g-5*log10(b.pc/10)-(s.g-5*log10(s.pc/10))
                        let metric:Float
                        switch k {
                        case .bright: metric=b.g
                        case .color: metric=abs(delta)
                        case .twin: metric=delta*delta+diff*diff/16
                        case .spectral,.neighbor: metric=d
                        }
                        let opt=Recommendation(kind:k,index:idx,distance:d,metric:metric,
                            spectrum:k == .spectral ? simbad[b.id]?.spectrum ?? "" : "")
                        precondition(GuideFeatures.star(s,b,opt,previous) == a.tokens)
                        return opt
                    }
                    let pick=await Intelligence.choose(star:s,spectrum:simbad[s.id]?.spectrum ?? "",
                                                       options:choices,previous:previous)
                    selected=pick.map { r.options[$0.slot].source }
                } else {
                    var seen=Set<String>()
                    let options=r.options.filter { seen.insert($0.source).inserted }
                    let pick=await Intelligence.nextWorld(from:planets[r.title]!,options:options.map { planets[$0.title]! })
                    selected=pick.map { options[$0].source }
                }
                let ms = -start.timeIntervalSinceNow*1000
                if let selected {
                    replies += 1
                    times.append(ms)
                    if selected == target { apple += 1 }
                }
                let line = "\(i) \(task) apple \(selected ?? "unavailable") lora \(r.options[j].source) target \(target) \(Int(ms)) ms"
                print(line)
                report += line + "\n"
                fflush(stdout)
                if i%600==60 && replies==0 { exit(2) }
            }
            func median(_ xs:[Double]) -> Double {
                let a=xs.sorted()
                return (a[(a.count-1)/2]+a[a.count/2])/2
            }
            let summary = "\(task) Apple \(apple)/\(replies) responses, LoRA \(gemma)/20, rules \(rules)/20, median ms Apple \(median(times)) LoRA \(median(local))"
            print(summary)
            report += summary + "\n"
            try report.write(to:url(".build/gemma/comparison.txt"),atomically:true,encoding:.utf8)
        }
    }
}
