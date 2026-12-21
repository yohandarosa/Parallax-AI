import Foundation
import simd

/// A photo and its map marker share one path, even if the user closes it mid-flight.
struct NebulaTransition {
    static let markerWidth: Float = 0.23
    private var phase: Float = 0
    private(set) var closing = false

    var progress: Float { SystemTransition(progress:phase).pullback }
    var mapOpacity: Float { 1 - SystemTransition(progress:phase / 0.22).pullback }
    var atMarker: Bool { phase == 0 }

    func width(zoom: Float) -> Float {
        Self.markerWidth + progress * (1.26 * zoom - Self.markerWidth)
    }

    mutating func finishOpening() { phase = 1 }
    mutating func close() { closing = true }

    mutating func advance(_ dt: Float) {
        phase = closing ? max(0,phase - dt/0.95) : min(1,phase + dt/2.5)
    }
}

/// Center is normalized to the viewport, radius to its width, as in the Metal shader.
struct StarDisc {
    let center: SIMD2<Float>
    let radius: Float
    let amount: Float
}

/// The same interpolation runs backwards when leaving the host's system.
struct SystemTransition {
    let progress: Float

    static let duration: Float = 1.65

    private func ease(_ start: Float, _ end: Float) -> Float {
        let t = min(1,max(0,(progress-start)/(end-start)))
        return t*t*(3-2*t)
    }

    var pullback: Float { ease(0,1) }
    var rings: Float { ease(0.18,0.82) }
    var planets: Float { ease(0.40,0.93) }
    var zone: Float { ease(0.67,1) }
    var orbitScale: Float { exp(1.05*(1-pullback)) }

    func disc(from start: StarDisc, to end: StarDisc) -> StarDisc {
        if progress <= 0 { return start }
        if progress >= 1 { return end }
        let t = pullback
        // Smooth in log space so a pinched-in star never snaps down to the default size.
        let radius = exp((1-t)*log(max(0.0001,start.radius)) + t*log(max(0.0001,end.radius)))
        return StarDisc(center:start.center+(end.center-start.center)*t,
                        radius:radius,amount:start.amount+(end.amount-start.amount)*t)
    }
}

/// A guided arrival starts on the live Gaia projection. Its clock only advances
/// after the flight has reached the host, independently of orbital simulation.
struct GuidedArrival {
    static let centering: Float = 0.52
    static let zoomDuration: Float = 0.85
    static let revealStart = centering + zoomDuration + 0.22
    var elapsed: Float = 0

    var centeringProgress: Float { SystemTransition(progress:elapsed / Self.centering).pullback }
    var zoom: Float {
        SystemTransition(progress:(elapsed - Self.centering) / Self.zoomDuration).pullback
    }
    var entry: Float { max(0,min(1,(elapsed - Self.revealStart) / SystemTransition.duration)) }
    var cameraScale: Float { 1 - 0.22 * zoom * (1 - SystemTransition(progress:entry).pullback) }

    func hostDisc(projection: SIMD2<Float>?, center: SIMD2<Float>, radius: Float) -> StarDisc {
        let start = projection ?? center
        let position = start + (center-start)*centeringProgress
        let size = 0.012 + (radius-0.012)*zoom
        return StarDisc(center:position,radius:size,amount:projection == nil ? 0 : 1)
    }
}

/// Translation is measured in screen points relative to the center of the scene.
struct SystemCamera {
    struct Frame {
        private(set) var scale: Float = 1
        private(set) var offset = SIMD2<Float>.zero

        mutating func resize(scale value: Float, from previous: SIMD2<Float>, to current: SIMD2<Float>,
                             extent: Float) {
            // The world coordinate beneath the old midpoint follows the new midpoint.
            offset = current + (offset - previous) * (value / scale)
            scale = value
            // Keep some of the scene reachable after repeated two-finger pans.
            let limit = extent * (scale + 0.8)
            offset = simd_clamp(offset, SIMD2(repeating:-limit), SIMD2(repeating:limit))
        }
    }

    static let exitScale: Float = 0.70
    static let minimumScale: Float = 0.24
    private(set) var system = Frame()
    private(set) var planet = Frame()
    private(set) var midpoint: SIMD2<Float>?
    var manual = false

    mutating func startPortrait() { planet = Frame() }
    mutating func returnToOverview() {
        // The portrait frame stays intact until the animated pullback finishes.
        system = Frame()
        manual = true
    }
    mutating func begin(at point: SIMD2<Float>) { midpoint = point }
    mutating func end() { midpoint = nil }

    /// Returns true once when a continuous pinch leaves the close-up.
    mutating func pinch(by factor: Float, at point: SIMD2<Float>, center: SIMD2<Float>,
                        extent: Float, portrait: Bool, maximum: Float) -> Bool {
        guard let last = midpoint else { return false }
        midpoint = point
        manual = true
        let previous = last-center, current = point-center
        var next = system.scale * factor
        if portrait {
            let requested = planet.scale * factor
            planet.resize(scale:min(2.4,max(Self.exitScale,requested)),from:previous,to:current,extent:extent)
            guard requested <= Self.exitScale else { return false }
            // Reveal the whole system even if the portrait was opened at high magnification.
            returnToOverview()
            next = requested / Self.exitScale
        }
        system.resize(scale:min(maximum,max(Self.minimumScale,next)),from:previous,to:current,extent:extent)
        return portrait
    }

    func starRadius(extent: Float, clearance: Float) -> Float {
        let scale = system.scale
        // At and below the overview scale even the smallest star recedes with its orbits.
        return min(0.105*extent*min(scale,1.3),max(4*min(scale,1),clearance*0.47))
    }
}

/// A short inward pinch is a dismissal, even at high magnification.
struct SurfacePinch {
    private var contraction: Float = 1

    mutating func update(zoom: inout Float, factor: Float) -> Bool {
        contraction *= factor
        if contraction > 1 {
            zoom = min(2.85,zoom*contraction)
            contraction = 1
        }
        return contraction <= 0.96
    }
}

struct StarPullback {
    let phase: Float
    let startRadius: Float
    let endRadius: Float

    static func advance(_ phase: Float, by dt: Float) -> Float {
        max(0,phase - dt/0.32)
    }

    func radius(at currentPhase: Float) -> Float {
        let t = min(1,max(0,currentPhase/max(phase,0.001)))
        let eased = t*t*(3-2*t)
        return endRadius*pow(startRadius/endRadius,eased)
    }

    static func ringOpacity(amount: Float) -> Float {
        let t = max(0,1-amount/0.22)
        return t*t*(3-2*t)
    }
}

/// The flight centers the target before this local shot starts.
struct StarPass {
    static let settle: Float = 0.32
    static let approach: Float = 1.28
    static let closeUp = settle + approach
    static let retreat: Float = 4.25
    static let wide = retreat + 1.0
    static let duration = wide + 0.25
    static let drift: Float = 0.045

    let wideRadius: Float
    let closeRadius: Float
    let initialZoom: Float

    func phase(at time: Float) -> Float {
        min(1,max(0,min((time-Self.settle)/Self.approach,(Self.wide-time)/(Self.wide-Self.retreat))))
    }

    func radius(phase: Float) -> Float {
        let t = phase*phase*(3-2*phase)
        return wideRadius*pow(closeRadius/wideRadius,t)
    }

    func zoom(at time: Float) -> Float {
        let t = min(1,max(0,(time-Self.closeUp)/(Self.retreat-Self.closeUp)))
        return initialZoom+(1-initialZoom)*t*t*(3-2*t)
    }
}

enum SystemTap: Equatable {
    case overview, host, planet(Int), home
}

enum SystemFocus {
    case overview, host, planet

    /// Compare projected centers so tiny inner orbits and off-center hosts remain tappable.
    func tap(at point: SIMD2<Float>, star: SIMD2<Float>, radius: Float,
             planets: [(Int,SIMD2<Float>)]) -> SystemTap {
        guard self == .overview else { return .overview }
        let distance = simd_distance(point,star)
        let nearest = planets.map { ($0.0,simd_distance(point,$0.1)) }.min { $0.1 < $1.1 }
        if let nearest, nearest.1 <= 24, nearest.1 < distance { return .planet(nearest.0) }
        return distance <= max(22,radius+4) ? .host : .home
    }
}
