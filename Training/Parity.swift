import Foundation

struct Reference: Decodable { let tokens: [Int]; let score: Float }
struct Trial: Decodable {
    struct Action: Decodable { let tokens: [Int]; let source: String }
    let task: String
    let options: [Action]
    let target: Int
}
@main
struct CheckInference {
    static func main() throws {
        let folder = CommandLine.arguments.dropFirst().first ?? ".build/gemma"
        let t = Date()
        let model = try GuideModel(URL(fileURLWithPath:"Data/Parallax.g8"))
        print("Load (ms)",-t.timeIntervalSinceNow*1000)
        let data = try Data(contentsOf:URL(fileURLWithPath:folder+"/reference.json"))
        let cases = try JSONDecoder().decode([Reference].self,from:data)
        var actual=[[Int]:Float]()
        var times=[Double]()
        var errors=[Float]()
        for i in stride(from:0,to:cases.count,by:6) {
            let group=cases[i..<min(i+6,cases.count)]
            let start=Date()
            let scores=try model.scores(group.map(\.tokens))
            if group.count == 6 { times.append(-start.timeIntervalSinceNow*1000) }
            for (p,a) in zip(scores,group) {
                if errors.count<3 { print("Swift",p,"PyTorch",a.score) }
                actual[a.tokens]=p
                errors.append(abs(p-a.score))
            }
        }
        times.sort()
        print(cases.count,"scores, max abs error",errors.max()!,"Batch 6 median / p95 (ms)",times[times.count/2],times[Int(ceil(Double(times.count)*0.95))-1])
        let rows = try String(contentsOfFile:folder+"/test.jsonl",encoding:.utf8)
            .split(separator:"\n").map { try JSONDecoder().decode(Trial.self,from:Data($0.utf8)) }
        let reference = Dictionary(uniqueKeysWithValues:cases.map { ($0.tokens,$0.score) })
        for task in ["star","planet"] {
            var n=0, exact=0, destinations=0, agree=0
            for sample in rows where sample.task==task {
                let options=sample.options
                func winner(_ scores: [[Int]:Float]) -> Int {
                    options.indices.max { scores[options[$0].tokens]! < scores[options[$1].tokens]! }!
                }
                let index=winner(actual)
                if index == winner(reference) { agree += 1 }
                if index == sample.target { exact += 1 }
                if options[index].source == options[sample.target].source { destinations += 1 }
                n += 1
            }
            print(task,n,"trials, exact",exact,"destination",destinations,"Swift/PyTorch agreement",agree)
            guard n == 600, agree == n else { exit(1) }
        }
        if (try? model.scores([[0]])) != nil || errors.max()! > 0.01 { exit(1) }
    }
}
