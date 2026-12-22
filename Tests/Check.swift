import Foundation
import simd

@main
struct Check {
    static func checkIdleFrameRate() {
        var rate = IdleFrameRate()
        for (now, expected): (Double, Float?) in [(10,nil),(12.99,nil),(13,30),(15.99,30),(16,15),(310,15)] {
            rate.update(now: now, eligible: true)
            precondition(rate.limit == expected)
        }
        let yaw = (0..<15).reduce(Float.zero) { total, _ in
            total + StarPass.drift * rate.timeStep(1.0 / 15)
        }
        precondition(abs(yaw - StarPass.drift) < 0.00001)
        precondition(rate.timeStep(5) == 0.1)
        rate.update(now: 311, eligible: false)
        precondition(rate.limit == nil && rate.timeStep(5) == 0.05)
        rate.update(now: 320, eligible: true)
        precondition(rate.limit == nil)
        rate.update(now: 323, eligible: true)
        precondition(rate.limit == 30)
        rate.update(now: 324, eligible: false)
        precondition(rate.limit == nil)
        print("OK idle frame rate, interaction reset and sky rotation speed")
    }

    static func checkGuidedArrival() {
        let start = SIMD2<Float>(0.87,0.22), center = SIMD2<Float>(0.5,0.39)
        let end = StarDisc(center:[0.54,0.41],radius:0.018,amount:1)
        for fps in [30,60,120] {
            var arrival = GuidedArrival()
            let initial = arrival.hostDisc(projection:start,center:center,radius:0.12)
            precondition(initial.center == start && initial.amount == 1)
            precondition(arrival.hostDisc(projection:nil,center:center,radius:0.12).amount == 0)
            var last = initial
            var peak: Float = 0
            var sawRings = false, sawPlanets = false
            for _ in 0..<(4*fps) {
                arrival.elapsed += 1/Float(fps)
                let reveal = SystemTransition(progress:arrival.entry)
                let host = arrival.hostDisc(projection:start,center:center,radius:0.12)
                let disc = reveal.disc(from:host,to:end)
                if arrival.elapsed <= GuidedArrival.centering {
                    precondition(disc.radius == initial.radius && arrival.cameraScale == 1)
                    precondition(simd_distance(disc.center,center) <= simd_distance(last.center,center))
                } else if arrival.entry == 0 {
                    precondition(simd_distance(disc.center,center) < 0.00001 && disc.radius >= last.radius)
                    precondition(reveal.rings == 0 && reveal.planets == 0)
                }
                if reveal.rings > 0 { precondition(peak >= 0.119); sawRings = true }
                if reveal.planets > 0 { precondition(sawRings); sawPlanets = true }
                precondition(simd_distance(disc.center,last.center) < 0.05)
                precondition(abs(disc.radius-last.radius) < 0.012)
                peak = max(peak,disc.radius)
                last = disc
            }
            precondition(sawPlanets && last.center == end.center && last.radius == end.radius)
            precondition(arrival.entry == 1 && arrival.cameraScale == 1)
        }
        print("OK guided centering, zoom, ellipse and planet reveal at 30 / 60 / 120 Hz")
    }

    static func checkGestures() {
        var camera = SystemCamera()
        let center = SIMD2<Float>(201,344), start = SIMD2<Float>(108,427)
        let moved = SIMD2<Float>(126,405)
        func pinch(_ factor: Float, _ point: SIMD2<Float>, portrait: Bool = false) -> Bool {
            camera.pinch(by:factor,at:point,center:center,extent:178,portrait:portrait,maximum:2.4)
        }
        func project(_ point: SIMD2<Float>, _ frame: SystemCamera.Frame) -> SIMD2<Float> {
            center + frame.offset + (point-center)*frame.scale
        }
        camera.begin(at:start)
        for (factor,point) in [(Float(1.7),start),(1.2,moved),(1.9,moved),(0.5,start)] {
            precondition(!pinch(factor,point))
            precondition(simd_distance(project(start,camera.system),point) < 0.001)
        }
        camera.end()
        let offset = camera.system.offset
        precondition(!pinch(2,moved) && camera.system.offset == offset)
        camera.startPortrait()
        camera.begin(at:start)
        precondition(!pinch(0.8,moved,portrait:true))
        precondition(simd_distance(project(start,camera.planet),moved) < 0.001)
        precondition(pinch(0.75,moved,portrait:true))
        precondition(abs(camera.system.scale - 0.6/SystemCamera.exitScale) < 0.0001)
        precondition(camera.planet.scale == SystemCamera.exitScale)
        let radius = camera.starRadius(extent:178,clearance:0)
        precondition(!pinch(0.5,moved))
        precondition(abs(camera.starRadius(extent:178,clearance:0) - radius*0.5) < 0.0001)
        precondition(!pinch(0.1,moved) && camera.system.scale == SystemCamera.minimumScale)
        camera.end()
        precondition(camera.midpoint == nil)
        camera.startPortrait()
        camera.begin(at:start)
        precondition(!pinch(1.7,moved,portrait:true))
        camera.end()
        let portrait = camera.planet
        camera.returnToOverview()
        precondition(camera.system.scale == 1 && camera.system.offset == .zero)
        precondition(camera.planet.scale == portrait.scale && camera.planet.offset == portrait.offset)
        print("OK tap returns to full orbits without snapping the planet")
        print("OK pinch anchor, moving midpoint, clamps, portrait exit and stellar scale")
    }

    static func checkMapNavigation() {
        let size = SIMD2<Float>(400, 850)
        var camera = Camera()
        camera.radius = 9
        func frame() -> Frame { camera.frame(width: 400, height: 850, scale: 1) }
        let start = frame()
        precondition(abs(start.solarDistancePC - 9) < 0.0001)
        let display = Readout(expert: true)
        let line = display.solarDistance(1 / Float(1).lightYears)
        precondition(line.contains("1.000 ly") && line.contains("9.46 trillion km"))
        precondition(display.solarDistance(0).contains("0 km"))
        camera.look(by: [20, 15])
        let after = frame()
        precondition(simd_distance(start.eye, after.eye) < 0.0001)
        let center = size * SIMD2(0.5, 0.45)
        for z: Float in [1, 9, 100] {
            let v = start.eye + z * start.forward
            let p = after.project(SIMD3(v.x,v.y,v.z))!
            precondition(p.x > center.x && p.y > center.y)
        }
        let anchor = camera.focus
        let delta = SIMD2<Float>(48, -27)
        var motion = MapFlight()
        motion.begin(at: center)
        motion.transform(logScale: 0, at: center + delta, screen: size, camera: &camera)
        precondition(!motion.moving && motion.navigated && camera.radius == 9)
        precondition(simd_distance(frame().project(anchor)!, center + delta) < 0.001)
        precondition(frame().solarDistancePC > 9)
        let destination = center + delta + SIMD2<Float>(-17, 18)
        motion.transform(logScale: 0.25, at: destination, screen: size, camera: &camera)
        motion.advance(1/60, camera: &camera, range: 9, reduced: true)
        precondition(simd_distance(frame().project(anchor)!, destination) < 0.001)
        precondition(camera.radius < 9 && frame().solarDistancePC != camera.radius)
        motion.end()
        precondition(motion.midpoint == nil && motion.navigated)
        print("OK drag direction, two-finger pan, combined zoom and heliocentric camera distance")
    }

    static func checkMapFlight() {
        let size = SIMD2<Float>(400,850)
        for fps in [30,60,120] {
            var camera = Camera()
            camera.radius = 9
            var motion = MapFlight()
            let origin = camera.frame(width:400,height:850,scale:1)
            let anchor = SIMD2<Float>(265,360)
            let target = origin.right*(65*9/420) + origin.up*(22.5*9/420)
            let point = SIMD3(target.x,target.y,target.z)
            let dt = 1/Float(fps)
            func advance(_ logScale: Float) {
                for _ in 0..<fps {
                    motion.push(logScale:logScale/Float(fps),at:anchor,screen:size)
                    motion.advance(dt,camera:&camera,range:9,reduced:false)
                    precondition(camera.radius > 0 && camera.radius.isFinite)
                }
                for _ in 0..<fps { motion.advance(dt,camera:&camera,range:9,reduced:false) }
                precondition(!motion.moving)
            }
            advance(1)
            let near = camera.frame(width:400,height:850,scale:1)
            precondition(simd_distance(near.project(point)!,anchor)<0.02)
            advance(2)
            let past = camera.frame(width:400,height:850,scale:1)
            precondition(past.project(point) == nil)
            precondition(simd_dot(past.eye-origin.eye,origin.forward)>9)
            advance(-3)
            let back = camera.frame(width:400,height:850,scale:1)
            precondition(simd_distance(back.eye,origin.eye) < 0.003)
            advance(-7)
            precondition(camera.radius > 1000)
            advance(14)
            let beyond = camera.frame(width:400,height:850,scale:1)
            precondition(simd_dot(beyond.eye-origin.eye,origin.forward)>100)
        }
        print("OK off-center traversal, reverse flight and deep zoom")
    }

    static func checkSystemTaps() {
        let star = SIMD2<Float>(146,342)
        let inner = star + SIMD2<Float>(10,2)
        let outer = star + SIMD2<Float>(-103,76)
        func tap(_ focus: SystemFocus, _ point: SIMD2<Float>) -> SystemTap {
            focus.tap(at:point,star:star,radius:5,planets:[(2,inner),(4,outer)])
        }
        precondition(tap(.overview,star) == .host)
        precondition(tap(.overview,inner) == .planet(2))
        precondition(tap(.overview,outer) == .planet(4))
        precondition(tap(.overview,.zero) == .home)
        for focus in [SystemFocus.host,.planet] {
            for location in [star,inner,outer,.zero] {
                precondition(tap(focus,location) == .overview)
            }
        }
        print("OK projected star, inner and outer planets, close-up return and empty sky")
    }

    static func checkNebulaReturn() {
        for fps in [30,60,120] {
            let dt = 1 / Float(fps)
            for opening: Float in [0.2,1.3,2.5,12] {
                var path = NebulaTransition()
                path.advance(opening)
                let initial = path.progress
                path.close()
                precondition(path.progress == initial)
                for _ in 0..<fps {
                    let before = path
                    path.advance(dt)
                    precondition(path.progress <= before.progress && path.mapOpacity >= before.mapOpacity)
                    for zoom: Float in [0.55,1,1.65,3] {
                        precondition(path.width(zoom:zoom) <= before.width(zoom:zoom))
                    }
                }
                precondition(path.atMarker && path.mapOpacity == 1 && path.progress == 0)
                precondition(path.width(zoom:3) == NebulaTransition.markerWidth)
            }
        }
        print("OK nebula return during opening and after zoom at 30, 60 and 120 Hz")
    }

    static func checkStarPullback() {
        var zoom: Float = 1
        var pinch = SurfacePinch()
        for _ in 0..<3 { precondition(!pinch.update(zoom:&zoom,factor:0.99)) }
        precondition(zoom == 1 && pinch.update(zoom:&zoom,factor:0.98))
        pinch = SurfacePinch()
        precondition(!pinch.update(zoom:&zoom,factor:1.2) && zoom > 1)
        precondition(!pinch.update(zoom:&zoom,factor:9) && zoom == 2.85)
        precondition(pinch.update(zoom:&zoom,factor:0.95) && zoom == 2.85)
        for phase: Float in [0.2,0.65,1] {
            let path = StarPullback(phase:phase,startRadius:0.55,endRadius:9)
            var last: Float = 0
            for i in 0...100 {
                let r = path.radius(at:phase*(1-Float(i)/100))
                precondition(r >= last && r <= 9)
                last = r
            }
            precondition(abs(path.radius(at:phase)-0.55) < 0.00001 && last == 9)
        }
        for fps in [30,60,120] {
            let dt = 1 / Float(fps)
            var phase: Float = 1
            var elapsed: Float = 0
            while phase > 0 {
                let next = StarPullback.advance(phase,by:dt)
                precondition(next < phase && next >= 0)
                phase = next
                elapsed += dt
            }
            precondition(elapsed >= 0.32 && elapsed < 0.32+dt)
            precondition(StarPullback.advance(phase,by:dt) == 0)
        }
        precondition(StarPullback.ringOpacity(amount:0) == 1)
        precondition(StarPullback.ringOpacity(amount:0.3) == 0)
        print("OK surface threshold, continuous pinch, camera pullback and selection ring")
    }

    static func checkStarPass() {
        let shot = StarPass(wideRadius:9,closeRadius:0.65,initialZoom:1.75)
        precondition(shot.phase(at:0) == 0 && shot.phase(at:0.25) == 0)
        precondition(shot.phase(at:2) == 1 && shot.phase(at:4) == 1)
        precondition(shot.phase(at:StarPass.duration) == 0)
        precondition(shot.zoom(at:0)==1.75 && shot.zoom(at:StarPass.wide)==1)
        for fps in [30,60,120] {
            var previous: Float = 9
            var camera = Camera()
            camera.focus = [2,-3,8]
            for frame in 0...Int(StarPass.duration*Float(fps)) {
                let t = Float(frame)/Float(fps)
                camera.radius = shot.radius(phase:shot.phase(at:t))
                camera.yaw += StarPass.drift/Float(fps)
                let projection = camera.frame(width:400,height:850,scale:1)
                precondition(simd_distance(projection.project(camera.focus)!,[200,382.5]) < 0.002)
                if t < StarPass.retreat { precondition(camera.radius <= previous+0.00001) }
                else { precondition(camera.radius >= previous-0.00001) }
                previous = camera.radius
            }
            precondition(abs(previous-9) < 0.00001)
        }
        print("OK star playback and centering at 30, 60 and 120 steps per second")
    }

    static func main() throws {
        checkIdleFrameRate()
        checkGuidedArrival()
        checkStarPass()
        checkSystemTaps()
        checkMapNavigation()
        checkMapFlight()
        checkStarPullback()
        checkNebulaReturn()
        checkGestures()
        let catalog = try Source.load(URL(fileURLWithPath:"Data/GCNS.bin"))
        precondition(catalog.count == 331312 && catalog[0].id == 5853498713190525696)
        let catalogIDs = Set(catalog.map(\.id))
        precondition(catalogIDs.count == catalog.count)
        precondition(catalog.filter { !$0.g.isFinite }.count == 431)
        let sizes = try StellarRadii(URL(fileURLWithPath:"Data/Radii.bin"),count:catalog.count)
        precondition(catalog.indices.filter { sizes[$0] != nil }.count == 125619)
        precondition(abs(sizes[0]!-0.1617)<0.00001)
        let novice = Readout(expert:false), expert = Readout(expert:true)
        precondition(novice.size(4.12,star:true) == "4 × Sun")
        precondition(expert.size(4.12,star:true) == "4.12 × Sun")
        precondition(novice.size(sizes[0],star:true) == "0.16 × Sun")
        precondition(novice.size(nil,star:false) == "Size unknown")
        precondition(expert.size(nil,star:true) == "Size unknown")
        let measurements = try Astrometry.read(URL(fileURLWithPath:"Data/Astrometry.bin"))
        precondition(measurements.count == catalog.count)
        print("Nearest (ly)",catalog[0].pc.lightYears)
        precondition(abs(catalog[0].pc.lightYears - 4.2465)<0.002)
        for (s,m) in zip(catalog,measurements) {
            precondition(m.low-1e-7 <= s.kpc && s.kpc <= m.high+1e-7)
            precondition(m.motion.isFinite && m.error > 0 && m.parallax.isFinite)
            precondition((0...360).contains(m.ra) && (-90...90).contains(m.dec))
        }
        var fieldIDs = Set<UInt64>()
        for (index,plate) in Plate.all.enumerated() {
            precondition(abs(simd_length(plate.center).lightYears-Float(plate.ly))<0.01)
            let data = try Data(contentsOf:URL(fileURLWithPath:"Data/Field\(index).bin"))
            precondition(data.count == [2265,11630,21652,6806][index]*32)
            // Fields store projected directions. Some of their IDs also occur in the 3D catalog.
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for offset in stride(from: 16, to: bytes.count, by: 32) {
                    let id = bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                    let inserted = fieldIDs.insert(UInt64(littleEndian: id)).inserted
                    precondition(inserted)
                }
            }
        }
        let overlap = fieldIDs.intersection(catalogIDs).count
        precondition(fieldIDs.count == 42_353 && overlap == 19)
        print("OK", fieldIDs.count, "field directions,", overlap, "IDs shared with GCNS")
        let db = try PlanetCatalog(URL(fileURLWithPath:"Data/Planets.json"),stars:catalog)
        precondition(db.hosts.count == 1070 && db.count == 1571)
        let knownHosts = Set(db.starIndices)
        var systems = 0
        for star in catalog.indices {
            if let visit = db.overview(for:star) {
                precondition(db.starIndices[visit.system] == star)
                let host = db.hosts[visit.system]
                precondition(host.planets[visit.planet].orbital || !host.planets.contains(where: \.orbital))
                systems += 1
            } else { precondition(!knownHosts.contains(star)) }
        }
        precondition(systems == 1070)
        print("OK destinations",systems,"systems and",catalog.count-systems,"other sources")
        precondition(Set(db.hosts.flatMap(\.planets).map(\.name)).count == db.count)
        precondition(db.hosts.flatMap(\.planets).filter(\.orbital).count == 1413)
        precondition(db.hosts[db.byStar[0]!].planets.map(\.name) == ["Proxima Cen d","Proxima Cen b"])
        precondition(db.hosts[0].planets.allSatisfy { $0.radius == nil })
        precondition(db.hosts[0].zone!.contains(0.04848))
        precondition(!db.hosts[0].zone!.contains(0.02881))
        let trap = db.hosts[db.trappist]
        precondition(trap.planets.count == 7 && trap.zone == nil)
        let e = trap.planets[trap.featured]
        precondition(e.name == "TRAPPIST-1 e" && e.period == 6.101013 && e.axis == 0.02925 &&
                     e.radius == 0.920 && e.flux == 0.646)
        precondition(db.hosts.flatMap(\.planets).filter { $0.radius != nil }.count == 641)
        precondition(novice.size(e.radius,star:false) == "0.9 × Earth")
        precondition(expert.size(e.radius,star:false) == "0.92 × Earth")
        let paths = db.hosts.flatMap(\.planets).compactMap(\.path)
        precondition(paths.filter { $0.eccentricity == 0 }.count == 196)
        precondition(paths.filter { $0.eccentricity == nil }.count == 208)
        precondition(paths.filter { $0.e > 0 && $0.e < 1 }.count == 1009)
        precondition(db.hosts[0].planets.allSatisfy { $0.eccentricity == 0 })
        let example = db.keplerExample!
        let featured = db.hosts[example.system].planets[example.planet]
        precondition(featured.name == "HD 17156 b" && featured.eccentricity == 0.6772)
        print("Kepler example",featured.path!.periapsis,featured.path!.apoapsis,"au")
        var largestResidual = 0.0, largestError: Float = 0
        for (i,h) in db.hosts.enumerated() {
            precondition(db.byStar[db.starIndices[i]] == i && String(catalog[db.starIndices[i]].id) == h.id)
            precondition(h.id != "4794830231453653888" && (1...7).contains(h.planets.count))
            if let z = h.zone { precondition(z.lowerBound>0 && z.upperBound>z.lowerBound) }
            var prev:Float = 0
            for p in h.planets {
                if p.orbital {
                    let r = h.scale(p.axis!)
                    precondition(r >= prev && r <= 1.001)
                    let path = p.path!
                    let a = path.axis
                    let peri = path.anomaly(days:0,offset:0)
                    let apo = path.anomaly(days:path.period/2,offset:0)
                    precondition(abs(simd_length(path.position(anomaly:peri))-path.periapsis) < a*1e-10)
                    precondition(abs(simd_length(path.position(anomaly:apo))-path.apoapsis) < a*1e-10)
                    let dt = path.period*1e-7
                    func speed(at t: Double) -> Double {
                        let x = path.position(anomaly:path.anomaly(days:t-dt,offset:0))
                        let y = path.position(anomaly:path.anomaly(days:t+dt,offset:0))
                        return simd_distance(x,y)/(2*dt)
                    }
                    let ratio = speed(at:0)/speed(at:path.period*0.5)
                    precondition(abs(ratio*path.periapsis/path.apoapsis-1)<1e-6)
                    let v = path.speedKMPerSecond(distance:path.periapsis)
                    precondition(abs(v/(speed(at:0)*OrbitPath.kmPerAU/86400)-1)<1e-6)
                    for k in -16...16 {
                        let time = Double(k)*path.period/16
                        let E = path.anomaly(days:time,offset:0.77)
                        let M = path.meanAnomaly(days:time,offset:0.77)
                        largestResidual = max(largestResidual,abs(E-path.e*sin(E)-M))
                        let xy = path.position(anomaly:E)
                        let repeated = path.position(anomaly:path.anomaly(days:time+path.period,offset:0.77))
                        precondition(simd_distance(xy,repeated) < 1e-9*a)
                        precondition(abs(path.distance(anomaly:E)-simd_length(xy)) < 1e-10*a)
                        let radius = r*190
                        let projection = OrbitProjection(path:path,focus:[199,312],radius:radius,
                            yaw:Float(k)*0.43,tilt:k % 2 == 0 ? 0.33 : 0.9,angle:-0.49)
                        let point = projection.point(radius:radius,anomaly:E)
                        let delta = point-projection.center, v = projection.inverse
                        let uv = SIMD2(delta.x*v.x+delta.y*v.y,delta.x*v.z+delta.y*v.w)
                        largestError = max(largestError,abs(simd_length(uv)-radius))
                    }
                    prev = r
                } else { precondition(p.path == nil) }
            }
        }
        precondition(largestResidual < 1e-12 && largestError < 0.001)
        print("Kepler residual",largestResidual,"rad, max projection error",largestError,"pt")
        // A linked transition must preserve the star through every frame, also on reversal.
        let end = StarDisc(center:[0.5,0.38],radius:0.105*0.45,amount:1)
        for zoom: Float in [0.35,1,1.65,2.85] {
            let start = StarDisc(center:[0.5,0.43],radius:0.364*zoom,amount:1)
            var last = start
            for i in 0...200 {
                let t = SystemTransition(progress:Float(i)/200)
                let pose = t.disc(from:start,to:end)
                precondition(pose.radius > 0 && pose.radius <= last.radius+0.000001 && pose.amount == 1)
                precondition(t.rings >= t.planets && t.planets >= t.zone)
                precondition(t.orbitScale >= 1 && t.orbitScale <= 3)
                if i == 0 { precondition(pose.center == start.center && pose.radius == start.radius && t.rings == 0) }
                if i == 200 { precondition(pose.center == end.center && pose.radius == end.radius && t.zone == 1) }
                last = pose
            }
        }
        let proxima = db.hosts[0]
        precondition(proxima.planets[1].period == 11.18465 && proxima.planets[1].axis == 0.04848)
        precondition(db.hosts.filter { !$0.planets.contains(where: { $0.orbital }) }.count == 122)
        let candidates = db.candidates()
        precondition(candidates.count >= 5 && Set(candidates.map(\.system)).count == candidates.count)
        precondition(candidates.contains(Visit(system:db.trappist,planet:trap.featured)))
        print("Guide",candidates.map { db.hosts[$0.system].planets[$0.planet].name })
        print("NASA",db.hosts.count,db.count,db.hosts.filter { $0.zone != nil }.count,"zones")
        let simbad = try SimbadIndex(URL(fileURLWithPath:"Data/SIMBAD.bin"))
        precondition(simbad[catalog[0].id]?.title == "Proxima Centauri")
        precondition(simbad[catalog[0].id]?.spectrum == "M5.5Ve")
        precondition(simbad[catalog[2].id]?.title == "Wolf 359")
        precondition(simbad[catalog[4].id]?.title == "Sirius B")
        precondition(simbad[3938910834965369984] == nil && simbad[3938910830669894016] == nil)
        var matches = 0, spectra = 0, aliases = 0
        for star in catalog {
            guard let object = simbad[star.id] else {
                precondition(star.pc > 30)
                continue
            }
            precondition(!object.identifier.isEmpty && !object.code.isEmpty && !object.description.isEmpty)
            matches += 1
            if !object.spectrum.isEmpty { spectra += 1 }
            if !object.alias.isEmpty { aliases += 1 }
        }
        precondition(matches == simbad.count && matches == 268824 && spectra == 72051 && aliases == 338)
        print("SIMBAD",matches,"objects,",spectra,"spectra,",aliases,"NAME aliases")
        var previous: Float = 0
        for star in catalog {
            precondition(previous <= star.pc && abs(simd_length(star.position)-star.pc) < 0.001)
            previous = star.pc
        }
        let clusters = try Cluster.read(URL(fileURLWithPath:"Data/Clusters.csv"),stars:catalog)
        let stops = SpectralStop.tour(stars:catalog,simbad:simbad)
        precondition(String(stops.map(\.family)) == "MKGFABD")
        precondition(StellarProfile.family("dM6") == "M" && StellarProfile.family("DA1.9") == "D")
        for uncertain in ["","?","A7+M2","M5/M6","G2?","K0-M0"] {
            precondition(StellarProfile.family(uncertain) == nil)
        }
        let guide = Guide(stars:catalog,clusters:clusters,stops:stops)
        for target in stops {
            let star = catalog[target.index]
            let profile = StellarProfile(star:star,object:simbad[star.id])!
            precondition(profile.seed == StellarProfile(star:star,object:simbad[star.id])!.seed)
            print(simbad[star.id]!.title,target.type,profile.basis)
            let options = guide.options(at:target.index,limit:catalog.count,visited:[target.index],
                                        previous:nil,spectrum:target.type)
            precondition(options.count<=5)
            for pick in options where pick.kind == .spectral {
                precondition(pick.spectrum == simbad[catalog[pick.index].id]?.spectrum)
                precondition(StellarProfile.family(pick.spectrum) != target.family)
            }
        }
        let first = guide.options(at:0,limit:310,visited:[0],previous:nil,spectrum:stops[0].type)
        precondition(first.contains { $0.kind == .spectral && $0.index == stops[1].index })
        precondition(StellarProfile(star:catalog[0],object:nil)?.basis == "BP−RP")
        let tour = guide.itinerary(from:.zero)
        precondition(tour.count == 8 && tour.first == .cluster(0))
        precondition(guide.itinerary(from:clusters[1].center).first == .cluster(1))
        for stop in tour {
            switch stop {
            case .cluster(let k):
                print(clusters[k].title,clusters[k].members.count,clusters[k].radius)
            case .detail(let k,let i):
                precondition(clusters[k].members.contains(i))
                precondition(simd_distance(catalog[i].position,clusters[k].center) <= 5)
                print(catalog[i].id,catalog[i].g)
            case .spectral: preconditionFailure("Separate tour")
            case .photo(let i):
                let jpeg = try Data(contentsOf:URL(fileURLWithPath:"Data/"+Plate.all[i].key+".jpg"))
                precondition(jpeg.prefix(2) == Data([255,216]))
            }
        }
        for n in [310,8703,catalog.count] {
            var seen = Set<Int>()
            var current = 0
            var previous: Recommendation.Kind?
            for _ in 0..<4 {
                seen.insert(current)
                let plans = guide.options(at:current,limit:n,visited:seen,previous:previous)
                precondition(!plans.isEmpty && Set(plans.map(\.index)).count == plans.count)
                for r in plans {
                    precondition(r.index<n && !seen.contains(r.index) && r.metric.isFinite)
                    if r.kind == .neighbor {
                        precondition(!(0..<n).contains { !seen.contains($0) && simd_distance(catalog[current].position,catalog[$0].position) < r.distance })
                    }
                }
                current = plans[0].index
                previous = plans[0].kind
            }
        }
        let missing = catalog.firstIndex { !$0.bp.isFinite && !$0.g.isFinite }!
        let plans = guide.options(at:missing,limit:catalog.count,visited:[],previous:nil)
        precondition(plans.allSatisfy { $0.kind != .twin && $0.kind != .color })
        let camera = Camera()
        let frame = camera.frame(width: 400,height: 800,scale: 1)
        let nearest = frame.project(catalog[0])!
        precondition(frame.pick(nearest,stars: catalog[..<100]) == 0)
        for index in stride(from: 0,to: catalog.count,by: 83) {
            var c = camera
            c.focus = catalog[index].position
            c.radius = 0.65
            let p = c.frame(width: 400,height: 800,scale: 1).project(catalog[index])!
            precondition(simd_distance(p,[200,360]) < 0.02)
        }
        print("OK",catalog.count,"sources,",catalog.filter{$0.pc<=10}.count,"within 10 pc,",catalog.filter{$0.pc<=30}.count,"within 30 pc.")
    }
}
