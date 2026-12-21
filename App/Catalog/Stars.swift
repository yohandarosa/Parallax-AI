import Foundation
import simd
import CryptoKit

struct Source {
    let id: UInt64
    let x,y,z,kpc,g,bp,rp: Float
    var position: SIMD3<Float> { [x,y,z] }
    var pc: Float { kpc * 1000 }

    static func load(_ file: URL) throws -> [Source] {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        // Row order is shared with the radius and astrometry tables. Verify it before binding.
        guard MemoryLayout<Source>.stride == 40, data.count == 331312 * 40,
              SHA256.hash(data: data).map({String(format:"%02x",$0)}).joined() ==
              "9f63ffb39f779de171239c9b174d014aebeaa54415bb0e781163eb5d5d0cdcfc"
        else { throw CocoaError(.fileReadCorruptFile) }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Source.self)) }
    }
}

struct Camera {
    var focus = SIMD3<Float>.zero
    var radius: Float = 12
    var yaw: Float = 0.6
    var pitch: Float = 0.22

    // Rotate around the eye so foreground and distant stars follow the same drag.
    mutating func look(by delta: SIMD2<Float>) {
        let eye = frame(width: 1, height: 1, scale: 1).eye
        yaw += delta.x * 0.006
        pitch = min(1.54, max(-1.54, pitch - delta.y * 0.006))
        let shift = eye - frame(width: 1, height: 1, scale: 1).eye
        focus += SIMD3(shift.x, shift.y, shift.z)
    }

    // One screen point corresponds to radius / focalLength parsecs at the focus plane.
    mutating func pan(by delta: SIMD2<Float>, width: Float) {
        guard width > 0 else { return }
        let basis = frame(width: width, height: 1, scale: 1)
        let shift = (basis.up * delta.y - basis.right * delta.x) * (radius / basis.screen.z)
        focus += SIMD3(shift.x, shift.y, shift.z)
    }

    func frame(width: Float, height: Float, scale: Float) -> Frame {
        let right = SIMD3<Float>(-sin(yaw),cos(yaw),0)
        let back = SIMD3<Float>(cos(yaw)*cos(pitch),sin(yaw)*cos(pitch),sin(pitch))
        let up = simd_cross(back,right)
        return Frame(eye: SIMD4(focus+back*radius,0), right: SIMD4(right,0),
                     up: SIMD4(up,0), forward: SIMD4(-back,0),
                     screen: [width,height,width*1.05,scale])
    }
}

// Screen coordinates in points on CPU, pixels on GPU.
struct Frame {
    var eye,right,up,forward,screen: SIMD4<Float>

    // GCNS positions are heliocentric. The zoom pivot can be anywhere in space.
    var solarDistancePC: Float { simd_length(SIMD3(eye.x, eye.y, eye.z)) }

    func project(_ star: Source) -> SIMD2<Float>? {
        project(star.position)
    }
    func project(_ position: SIMD3<Float>) -> SIMD2<Float>? {
        let v = SIMD4<Float>(position,0)-eye
        let z = simd_dot(v,forward)
        guard z > 0.001 else { return nil }
        return [screen.x*0.5 + simd_dot(v,right)*screen.z/z,
                screen.y*0.45 - simd_dot(v,up)*screen.z/z]
    }
    func pick(_ tap: SIMD2<Float>, stars: ArraySlice<Source>) -> Int? {
        var result: Int?
        var best: Float = 15
        for i in stars.indices {
            let s = stars[i]
            guard let p = project(s) else { continue }
            let distance = simd_distance(p,tap)
            if distance > 15 { continue }
            // Give brighter symbols a larger touch target in crowded fields.
            let score = distance + (s.g.isFinite ? min(9,max(0,s.g-6))*0.55 : 5)
            if score < best { best = score; result = i }
        }
        return result
    }
}

extension Float {
    // IAU parsec (648000 / pi au), Julian light-year (365.25 d × c).
    var lightYears: Float { self * 3.261563777 }
    func decimal(_ digits: Int = 2) -> String {
        guard isFinite else { return "—" }
        return String(format:"%.*f",digits,self)
    }
}

struct Astrometry {
    let low, high, pmRA, pmDec, parallax, error, ra, dec: Float
    var motion: Float { hypot(pmRA,pmDec) }

    static func read(_ url: URL) throws -> [Astrometry] {
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count == 331312 * 32,
              SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == "9e12749dddb4d8639e1c37ca0a084ee219573056642a894c1169b7bba1db5e0e"
        else { throw CocoaError(.fileReadCorruptFile) }
        return data.withUnsafeBytes { Array($0.bindMemory(to:Astrometry.self)) }
    }
}

/// Signed distance along the viewing direction. Crossing zero translates the
/// orbit pivot ahead of the eye instead of reversing the view or clipping zoom.
struct MapFlight {
    private var depth: Float?
    private var pending: Float = 0
    private var ray = SIMD2<Float>.zero
    var moving: Bool { pending != 0 }
    private(set) var navigated = false
    private(set) var midpoint: SIMD2<Float>?

    mutating func begin(at point: SIMD2<Float>) {
        midpoint = point
        pending = 0
    }

    mutating func end() { midpoint = nil }

    mutating func transform(logScale: Float, at point: SIMD2<Float>, screen: SIMD2<Float>,
                            camera: inout Camera) {
        guard let previous = midpoint, screen.x > 0 else { return }
        midpoint = point
        if previous != point {
            camera.pan(by: point - previous, width: screen.x)
            navigated = true
        }
        if logScale != 0 || moving { push(logScale: logScale, at: point, screen: screen) }
    }

    mutating func push(logScale: Float, at point: SIMD2<Float>, screen: SIMD2<Float>) {
        guard screen.x > 0 else { return }
        navigated = true
        ray = (point-screen*SIMD2(0.5,0.45))/(screen.x*1.05)
        if logScale*pending < 0 { pending = 0 }
        pending += logScale
    }

    mutating func advance(_ dt: Float, camera: inout Camera, range: Float, reduced: Bool) {
        guard moving else { return }
        let step = reduced || abs(pending)<0.0001 ? pending : pending*(1-exp(-dt/0.065))
        pending -= step
        let start = depth ?? camera.radius
        // Logarithmic at large distances, approximately linear through nearby stars.
        let unit = range*0.6
        let end = max(-5000,min(5000,unit*sinh(asinh(start/unit)-step*log(2))))
        let distance = start-end
        let pivot = max(0.35,end)
        let basis = camera.frame(width:1,height:1,scale:1)
        let sideways = basis.right*ray.x - basis.up*ray.y
        let shift = basis.forward*(distance+pivot-camera.radius) + sideways*distance
        camera.focus += SIMD3(shift.x,shift.y,shift.z)
        camera.radius = pivot
        depth = end
    }
}
