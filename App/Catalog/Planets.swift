import Foundation
import CryptoKit
import simd

struct Planet: Decodable {
    let name: String
    let period, axis, radius, flux: Double?
    let eccentricity: Double?
    let year: Int
    let method: String
    var orbital: Bool { axis != nil && period != nil }
    var technique: String { method }

    var path: OrbitPath? {
        guard let period, let axis else { return nil }
        return OrbitPath(period:period,axis:axis,eccentricity:eccentricity)
    }
}

/// Times are in days and distances in au. Offsets are illustrative fractions of a period.
/// The archive's optional e is retained so the UI can distinguish unknown from zero.
struct OrbitPath {
    let period, axis: Double
    let eccentricity: Double?
    var e: Double { eccentricity ?? 0 }
    var minorRatio: Double { sqrt((1-e)*(1+e)) }
    var periapsis: Double { axis*(1-e) }
    var apoapsis: Double { axis*(1+e) }

    func meanAnomaly(days: Double, offset: Double) -> Double {
        (days.truncatingRemainder(dividingBy:period)/period+offset).remainder(dividingBy:1)*2*Double.pi
    }

    // Bracketed Newton iteration on [-pi,pi]. Bisection handles near-parabolic cases.
    func anomaly(days: Double, offset: Double) -> Double {
        let m = meanAnomaly(days:days,offset:offset)
        if e == 0 || m == 0 { return m }
        var lo = -Double.pi, hi = Double.pi, x = m
        for _ in 0..<54 {
            let residual = x-e*sin(x)-m
            if abs(residual) < 1e-14 { break }
            if residual > 0 { hi = x } else { lo = x }
            let candidate = x-residual/(1-e*cos(x))
            x = candidate > lo && candidate < hi ? candidate : (lo+hi)*0.5
        }
        return x
    }

    func position(anomaly: Double) -> SIMD2<Double> {
        axis * SIMD2(cos(anomaly)-e,minorRatio*sin(anomaly))
    }

    func distance(anomaly: Double) -> Double { axis*(1-e*cos(anomaly)) }

    // Two-body speed in the orbital plane, independent of the display time multiplier.
    static let kmPerAU = 149_597_870.7
    func speedKMPerSecond(distance: Double) -> Double {
        let scale = 2*Double.pi*axis*Self.kmPerAU/(period*86_400)
        return scale*sqrt(2*axis/distance-1)
    }
}

/// Project the orbital plane and share the same basis with the Metal path shader.
/// The focus is the star. The center of the ellipse is displaced by -a*e.
struct OrbitProjection {
    let major, minor: SIMD2<Float>
    let center: SIMD2<Float>
    let inverse: SIMD4<Float>

    init(path: OrbitPath, focus: SIMD2<Float>, radius: Float, yaw: Float, tilt: Float, angle: Float) {
        let x = cos(yaw), y = sin(yaw), c = cos(angle), s = sin(angle)
        major = [c*x-s*y*tilt,s*x+c*y*tilt]
        minor = SIMD2(-c*y-s*x*tilt,-s*y+c*x*tilt)*Float(path.minorRatio)
        center = focus - major*(radius*Float(path.e))
        let det = major.x*minor.y-major.y*minor.x
        inverse = SIMD4(minor.y,-minor.x,-major.y,major.x)/det
    }

    func point(radius: Float, anomaly: Double) -> SIMD2<Float> {
        center + radius*(major*Float(cos(anomaly))+minor*Float(sin(anomaly)))
    }
}

struct PlanetHost: Decodable {
    let id, host: String
    let teff, logL, logG: Double?
    let planets: [Planet]

    // Kopparapu et al. (2014), table 1, 1 Earth mass.
    // Conservative screening for dwarfs, not a stellar classification.
    var zone: ClosedRange<Double>? {
        guard let teff, (2600...7200).contains(teff), let logL, let logG,
              (4...5.6).contains(logG) else { return nil }
        let t = teff-5780
        let inner = 1.107+t*(1.332e-4+t*(1.58e-8+t*(-8.308e-12-t*1.931e-15)))
        let outer = 0.356+t*(6.171e-5+t*(1.698e-9+t*(-3.198e-12-t*5.575e-16)))
        let luminosity = pow(10.0,logL)
        return sqrt(luminosity/inner)...sqrt(luminosity/outer)
    }
    var featured: Int {
        planets.firstIndex { $0.name == "TRAPPIST-1 e" || $0.name == "Proxima Cen b" }
            ?? planets.firstIndex(where: \.orbital) ?? 0
    }
    var fastest: Double? { planets.filter(\.orbital).compactMap(\.period).min() }
    // A single linear scale keeps the eccentricity and habitable-zone crossings intact.
    var frameRadius: Double {
        let far = planets.compactMap { $0.path?.apoapsis }.max() ?? 0
        if let single = centeredPath { return single.axis }
        guard let zone, zone.lowerBound < 1.3*far else { return far }
        return max(far,min(zone.upperBound,far*1.3))
    }

    // A lone orbit with no visible habitable zone can fill the frame symmetrically.
    var centeredPath: OrbitPath? {
        guard planets.count == 1, let path = planets.first?.path else { return nil }
        if let zone, zone.lowerBound <= path.apoapsis*1.3 { return nil }
        return path
    }

    func scale(_ au: Double) -> Float {
        let size = frameRadius
        return size > 0 ? Float(au/size) : 0
    }

    var maxZoom: Float {
        guard let inner = planets.compactMap({$0.path?.axis}).min() else { return 2.4 }
        return min(500,max(2.4,0.65/scale(inner)))
    }
}

struct Visit: Equatable {
    let system: Int
    let planet: Int
}

struct PlanetCatalog {
    let hosts: [PlanetHost]
    let starIndices: [Int]
    let byStar: [Int:Int]
    let count: Int
    let trappist: Int
    let keplerExample: Visit?

    init(_ url: URL, stars: [Source]) throws {
        let data = try Data(contentsOf:url)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() ==
                "5223c69c52a55aff510a07d300c3503e2198d518e9630e8b8fc531317f2adbd8"
        else { throw CocoaError(.fileReadCorruptFile) }
        let systems = try JSONDecoder().decode([PlanetHost].self,from:data)
        var mapping = [Int:Int](), indices = [Int]()
        var next = 0
        // Both files follow the identical GCNS distance order.
        for i in stars.indices where next < systems.count {
            if stars[i].id == UInt64(systems[next].id) {
                indices.append(i)
                mapping[i] = next
                next += 1
            }
        }
        guard next == systems.count,let first = systems.firstIndex(where:{$0.host == "TRAPPIST-1"}) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        hosts = systems
        starIndices = indices
        byStar = mapping
        trappist = first
        keplerExample = systems.indices.lazy.compactMap { i -> Visit? in
            guard let j = systems[i].planets.firstIndex(where:{ $0.name == "HD 17156 b" && $0.path?.eccentricity != nil }) else { return nil }
            return Visit(system:i,planet:j)
        }.first
        count = systems.reduce(0){ $0 + $1.planets.count }
    }

    /// The catalog association controls entry, even if a path cannot be drawn.
    func overview(for star: Int) -> Visit? {
        guard let system = byStar[star] else { return nil }
        let host = hosts[system]
        let planet = host.planets[host.featured].orbital ? host.featured :
            host.planets.firstIndex(where: \.orbital) ?? host.featured
        return Visit(system:system,planet:planet)
    }

    // Transparent baseline for the local guide. No claim about habitability.
    func candidates() -> [Visit] {
        var ranked = [(Visit,Double)]()
        for (i,h) in hosts.enumerated() {
            for (j,p) in h.planets.enumerated() where p.orbital {
                guard let r = p.radius, let f = p.flux, (0.65...1.65).contains(r),
                      (0.25...1.6).contains(f) else { continue }
                ranked.append((Visit(system:i,planet:j),abs(log(r))+0.4*abs(log(f))))
            }
        }
        var seen = Set<Int>()
        return ranked.sorted { $0.1 < $1.1 }.map(\.0).filter {seen.insert($0.system).inserted}
    }
}
