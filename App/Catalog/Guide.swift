import Foundation
import simd
import CryptoKit

struct Cluster {
    let title: String
    let members: [Int]
    let center: SIMD3<Float>
    let radius: Float

    static func read(_ url: URL, stars: [Source]) throws -> [Cluster] {
        let data = try Data(contentsOf: url)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() ==
                "79873ed7ab7aa3a7e4338e91a29e05dd690b36aa40434485deca9ee77ce8228f"
        else { throw CocoaError(.fileReadCorruptFile) }
        let rows = String(decoding:data,as:UTF8.self).split(whereSeparator: \.isNewline).dropFirst()
        var lookup = [UInt64:String]()
        for row in rows {
            let f = row.split(separator:",")
            guard f.count == 4, let id = UInt64(f[0]), lookup[id] == nil
            else { throw CocoaError(.fileReadCorruptFile) }
            lookup[id] = String(f[1])
        }
        var groups = [String:[Int]]()
        for i in stars.indices {
            if let key = lookup[stars[i].id] { groups[key,default:[]].append(i) }
        }
        return try [("Hyades","Hyades",920),("ComaBer","Coma Berenices",212)].map { key,title,n in
            guard let members = groups[key],members.count == n else { throw CocoaError(.fileReadCorruptFile) }
            // Robust camera target only, not a published barycentre.
            func median(_ axis: Int) -> Float { members.map { stars[$0].position[axis] }.sorted()[n/2] }
            let center = SIMD3<Float>(median(0),median(1),median(2))
            let distances = members.map { simd_distance(stars[$0].position,center) }.sorted()
            return Cluster(title:title,members:members,center:center,radius:distances[n/2]*3.2)
        }
    }
}

struct Plate {
    let key, title, target, note: String
    let ra, dec: Float
    let ly: Int
    let credit: [String]
    static let all = [
        Plate(key:"heic0601a",title:"Orion",target:"M42",
              note:"A cloud where new stars form.",
              ra:83.7905417,dec:-5.4139778,ly:1400,
            credit:["NASA, ESA, M. Robberto (Space Telescope","Science Institute/ESA) and the Hubble","Space Telescope Orion Treasury Project Team"]),
        Plate(key:"heic0305a",title:"Omega Nebula",target:"M17",
              note:"A close look at a star-forming region.",
              ra:275.19725,dec:-16.1556778,ly:5500,
            credit:["European Space Agency, NASA, and","J. Hester (Arizona State University)"]),
        Plate(key:"heic0910h",title:"Butterfly Nebula",target:"NGC 6302",
              note:"Two lobes of gas around a dying star.",
              ra:258.4323333,dec:-37.103475,ly:4000,
            credit:["NASA, ESA and the Hubble SM4 ERO Team"]),
        Plate(key:"heic1310a",title:"Ring Nebula",target:"M57",
              note:"A shell of gas seen from Earth.",
              ra:283.3967083,dec:33.028925,ly:2500,
            credit:["NASA, ESA, and C. Robert O’Dell","(Vanderbilt University)."])
    ]
}

enum Stop: Equatable {
    case cluster(Int), detail(Int,Int), photo(Int), spectral(Int)
    var group: Int? {
        switch self { case .cluster(let k),.detail(let k,_): return k; case .photo, .spectral: return nil }
    }
    var plate: Plate? { if case .photo(let i) = self { return Plate.all[i] }; return nil }
}

struct Recommendation {
    enum Kind: String { case neighbor, color, bright, twin, spectral }
    let kind: Kind
    let index: Int
    let distance: Float
    let metric: Float
    var spectrum: String = ""

    var action: String {
        switch kind {
        case .neighbor: return "Visit neighbor"
        case .color: return "Compare colors"
        case .bright: return "Visit bright star"
        case .twin: return "Compare profiles"
        case .spectral: return "Visit type "+spectrum
        }
    }
    var caption: String {
        switch kind {
        case .neighbor: return "Neighbor at \(distance.lightYears.decimal(4)) ly"
        case .color: return String(format:"Color contrast • Δ BP−RP %.2f",metric)
        case .bright: return String(format:"Within 16.31 ly • G %.2f",metric)
        case .spectral: return "Different spectral family · "+spectrum
        case .twin: return "Similar profile at \(distance.lightYears.decimal()) ly"
        }
    }
    var radius: Float {
        switch kind {
        case .neighbor: return max(0.06,min(2,distance*1.6))
        case .bright: return 1.8
        case .twin, .spectral: return 0.75
        case .color: return 0.42
        }
    }
}

struct Guide {
    let stars: [Source]
    let clusters: [Cluster]
    let stops: [SpectralStop]

    func itinerary(from origin: SIMD3<Float>) -> [Stop] {
        let order = clusters.indices.sorted {
            simd_distance(clusters[$0].center,origin) < simd_distance(clusters[$1].center,origin)
        }
        var stops = [Stop]()
        for k in order {
            let c = clusters[k]
            stops.append(.cluster(k))
            let core = c.members.filter { stars[$0].g.isFinite && simd_distance(stars[$0].position,c.center) <= 5 }
            if let i = core.min(by:{stars[$0].g < stars[$1].g}) { stops.append(.detail(k,i)) }
        }
        return stops + Plate.all.indices.map(Stop.photo)
    }

    // One exhaustive nearest-neighbour pass in position and the colour–magnitude plane.
    func options(at index: Int, limit: Int, visited: Set<Int>, previous: Recommendation.Kind?, spectrum: String = "", hosts: Set<Int> = []) -> [Recommendation] {
        let star = stars[index]
        let color = star.bp-star.rp
        let absolute = star.g - 5*log10(star.pc/10)
        var nearestHost: Recommendation?
        var nearest: Recommendation?, contrast: Recommendation?, bright: Recommendation?, twin: Recommendation?
        for i in 0..<limit where i != index && !visited.contains(i) {
            let s = stars[i]
            let d = simd_distance(s.position,star.position)
            if !hosts.isEmpty && hosts.contains(i) && d < (nearestHost?.distance ?? .infinity) {
                nearestHost = Recommendation(kind:.neighbor,index:i,distance:d,metric:d)
            }
            if d < nearest?.distance ?? .infinity {
                nearest = Recommendation(kind:.neighbor,index:i,distance:d,metric:d)
            }
            let delta = abs(s.bp-s.rp-color)
            if d <= 5 {
                if s.g.isFinite && s.g < bright?.metric ?? .infinity {
                    bright = Recommendation(kind:.bright,index:i,distance:d,metric:s.g)
                }
                if delta.isFinite && delta > contrast?.metric ?? 0 {
                    contrast = Recommendation(kind:.color,index:i,distance:d,metric:delta)
                }
            }
            if delta.isFinite && absolute.isFinite && s.g.isFinite {
                let diff = s.g - 5*log10(s.pc/10) - absolute
                let score = delta*delta + diff*diff/16
                if score < twin?.metric ?? .infinity {
                    twin = Recommendation(kind:.twin,index:i,distance:d,metric:score)
                }
            }
        }
        var choices = [nearestHost ?? nearest,contrast,bright,twin].compactMap { $0 }
        if let sourceType = StellarProfile.family(spectrum) {
            let eligible = stops.filter { $0.index < limit && !visited.contains($0.index) &&
                                          $0.index != index && $0.family != sourceType }
            let start = stops.firstIndex { $0.family == sourceType } ?? -1
            let order = stops.dropFirst(start+1) + stops.prefix(start+1)
            if let target = order.first(where:{ stop in eligible.contains { $0.index == stop.index } }) {
                let d = simd_distance(stars[target.index].position,star.position)
                choices.append(Recommendation(kind:.spectral,index:target.index,distance:d,metric:d,spectrum:target.type))
            }
        }
        func utility(_ r: Recommendation) -> Float {
            let novelty: Float = previous == r.kind ? -3 : 0
            switch r.kind {
            case .spectral: return novelty + 1.99
            case .neighbor: return novelty + 1/(0.18+r.distance)
            case .color: return novelty + min(3,r.metric)*0.63
            case .bright: return novelty + max(0,(12-r.metric)/4)
            case .twin: return novelty + 1.5/(1+10*r.metric)
            }
        }
        choices.sort { utility($0) > utility($1) }
        var seen = Set<Int>()
        return choices.filter { seen.insert($0.index).inserted }
    }
}

extension Plate {
    // Central pointing and rounded "Distance" field from each ESA/Hubble image page.
    var center: SIMD3<Float> {
        let a = ra * .pi / 180, b = dec * .pi / 180
        let v = SIMD3<Float>(cos(b)*cos(a),cos(b)*sin(a),sin(b))
        let galactic = SIMD3<Float>(
            simd_dot(v,[-0.0548755604,-0.8734370902,-0.4838350155]),
            simd_dot(v,[0.4941094279,-0.4448296300,0.7469822445]),
            simd_dot(v,[-0.8676661490,-0.1980763734,0.4559837762]))
        return galactic * (Float(ly)/Float(1).lightYears)
    }
}
