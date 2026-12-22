import CoreText
import UIKit
import ZeroKitCore
import ZeroKitIOS
import simd

// Count the explorer subtree only. UIKit owns the window and its hosting views.
extension UIView {
    var explorerViewCount: Int { subviews.reduce(1) { $0 + $1.explorerViewCount } }
}

final class Explorer: UIViewController, ZeroKitIOSPageController {
    private var sky: Sky!
    private var camera = Camera()
    private var identity: SimbadObject?
    private var selected: Int? {
        didSet {
            attended = 0
            engaged = false
            identity = selected.flatMap { sky.simbad[sky.stars[$0].id] }
            sky.globe.profile = selected.flatMap { StellarProfile(star:sky.stars[$0],object:identity) }
            pullback = nil
            starPass = nil
            sky.globe.time = 0
            sky.globe.zoom = 1
            sky.globe.angles = .zero
            surfaceWanted = sky.globe.profile != nil
            surfacePhase = reduced && surfaceWanted ? 1 : 0
        }
    }
    private var surfacePinch = SurfacePinch()
    private var consumePinch = false
    private var pullback: StarPullback?
    private var mapFlight = MapFlight()
    private var starPass: StarPass?
    private var surfaceWanted = false
    private var surfacePhase: Float = 0 {
        didSet { sky.globe.amount = surfacePhase*surfacePhase*(3-2*surfacePhase) }
    }
    private var onSurface: Bool { surfaceWanted && flight == nil && sky.globe.profile != nil }
    private var spectralTour: Bool { if case .spectral = stop { return true }; return false }
    private var orbit = !UIAccessibility.isReduceMotionEnabled
    private var drag: CGPoint?
    private var field = CGRect.zero
    private var flight: (start: Camera, end: Camera, elapsed: Float, duration: Float)?
    private var about = false
    #if DEBUG
    private var benchmark: FrameBenchmark?
    private var launchBenchmark = ProcessInfo.processInfo.arguments.contains("-frameBenchmark")

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard launchBenchmark, sky != nil else { return }
        launchBenchmark = false
        settings = true
        handleTap(id: "benchmark", pointPt: .zero)
    }
    #endif
    private var settings = false
    private var focusPicker = false
    private var expert = UserDefaults.standard.bool(forKey:"display.expert") {
        didSet { UserDefaults.standard.set(expert,forKey:"display.expert") }
    }
    private var debug = UserDefaults.standard.bool(forKey:"display.debug") {
        didSet { UserDefaults.standard.set(debug,forKey:"display.debug"); sampledAt = 0 }
    }
    private var readout: Readout { Readout(expert:expert) }
    private var trace = GuideTrace()
    private var sampledAt: TimeInterval = 0
    private var projected = 0
    private var debugText = ""
    private var mode = 0
    private var limits = [Int]()
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func loadView() {
        do {
            let canvas = try ZeroKitIOSCanvasView()
            let sky = try Sky(device: canvas.compositor.device)
            self.sky = sky
            let catalog = sky.stars, radii = sky.radii, simbad = sky.simbad, planets = sky.planets
            indexTask = Task.detached(priority:.userInitiated) {
                DiscoveryIndex(stars:catalog,radii:radii,simbad:simbad,planets:planets)
            }
            pool = TexturePool(device:canvas.compositor.device,commandQueue:canvas.compositor.commandQueue,maxBudgetMB:48)
            pool.onTextureReady = { [weak self] _ in self?.render() }
            for plate in Plate.all {
                if let url = Bundle.main.url(forResource:plate.key,withExtension:"jpg") {
                    pool.requestImage(url:url,key:plate.key,maxPixelSize:1500)
                }
            }
            limits = [sky.stars.count, sky.stars.prefix { $0.pc <= 30 }.count,
                      sky.stars.prefix { $0.pc <= 10 }.count]
            sky.count = limits[mode]
            camera.radius = mapRadius
            camera.yaw = 0.19
            // Draw the sky before ZeroKit samples the backdrop for its glass panels.
            canvas.compositor.customBackdrop = sky.draw
            canvas.followSystemAppearance = false
            canvas.isLightMode = false
            canvas.tracksTwoFingerMotion = true
            canvas.controller = self
            view = canvas
        } catch {
            let errorView = UILabel()
            errorView.backgroundColor = .black
            errorView.numberOfLines = 0
            errorView.textAlignment = .center
            errorView.textColor = .white
            errorView.text = "Parallax AI\n\n" + "Unable to load the local catalog or renderer."
            view = errorView
        }
    }

    private var world: Visit?
    private var directory = false
    private var page = 0
    private var listed = [Int]()
    private var alphabetical = false
    private var catalogSlider = CGRect.zero
    private let perPage = 7
    private var pages: Int { (listed.count+perPage-1)/perPage }
    private var focus: SystemFocus = .overview
    private var zoomed: Bool { focus == .planet }
    private var guideEngine: GuideEngine = .parallax
    private var lastPlanet: Planet?
    private var comparison: (Planet,Lens)?

    // MARK: - Planetary systems

    private func openSystem(_ visit: Visit) {
        let o = sky.system, db = sky.planets
        let host = db.hosts[visit.system], i = db.starIndices[visit.system]
        let star = sky.stars[i]
        surfaceWanted = false
        surfacePhase = 0
        starPass = nil
        directory = false
        drag = nil
        focus = .overview
        comparison = nil
        if sky.globe.profile == nil { sky.globe.profile = StellarProfile(star:star,object:nil) }
        o.host = host
        o.starIndex = i
        o.index = visit.planet
        o.days = 0
        o.clock = 0
        o.camera = SystemCamera()
        o.rotation = .zero
        o.tilt = 0.83
        o.yaw = 0
        o.beginArrival(guided:autoGuide,reduced:reduced)
        o.focus = 0
        o.hostFocus = 0
        world = visit
        attended = 0
        engaged = false
    }

    private func pickPlanet(_ i: Int, close: Bool) {
        guard let old = world,let host = sky.system.host, host.planets.indices.contains(i) else { return }
        let p = host.planets[i]
        sky.system.index = i
        focus = close || !p.orbital ? .planet : .overview
        if zoomed { sky.system.camera.startPortrait() }
        sky.system.rotation = .zero
        session.worlds.insert(p.name)
        comparison = nil
        if let prior = lastPlanet, prior.name != p.name {
            let choices = WorldAction.choices(prior,[p],nil)
            if let action = session.worldChoice(choices,scores:nil,options:[p],distances:[]) {
                comparison = (prior,action.lens)
            }
        }
        lastPlanet = p
        world = Visit(system:old.system,planet:i)
        engaged = false
        attended = 0
        engage("Planet selected")
    }

    private func takeOverSystem() {
        guard autoGuide else { return }
        sky.system.takeOverArrival()
        interruptGuide()
        dwell = 0
    }

    private func showOrbits() {
        if zoomed { sky.system.camera.returnToOverview() }
        focus = .overview
        session.prefer(.system)
    }

    private func stepWorld(_ dt: Float) -> Bool {
        guard !directory else { return false }
        let o = sky.system
        if flight != nil { stepFlight(dt) }
        else if !reduced { camera.yaw += dt*StarPass.drift }
        if !reduced {
            o.days += Double(dt)*(o.host?.fastest ?? 0)/18
            o.clock += dt
            sky.globe.time += dt
            if autoGuide { o.yaw += dt*0.042 }
        }
        let leaving = autoGuide && dwell > duration-1 && !choosing && proposal != nil
        if reduced { o.beginArrival(guided:false,reduced:true) }
        else if var arrival = o.guidedArrival {
            if flight == nil {
                arrival.elapsed += dt
                camera.radius = mapRadius * arrival.cameraScale
            }
            o.entry = arrival.entry
            o.guidedArrival = arrival.entry < 1 ? arrival : nil
        }
        else if startingGuide { o.entry = StarPullback.advance(o.entry,by:dt) }
        else if leaving { o.entry = max(0,duration-dwell) }
        else { o.entry = min(1,o.entry+dt/SystemTransition.duration) }
        o.focus = reduced ? (zoomed ? 1 : 0) : zoomed ? min(1,o.focus+dt/1.1) : max(0,o.focus-dt/0.85)
        o.hostFocus = reduced ? (focus == .host ? 1 : 0) : focus == .host
            ? min(1,o.hostFocus+dt/0.78) : max(0,o.hostFocus-dt/0.52)
        if autoGuide && flight == nil {
            if !startingGuide { dwell += dt*speed }
            let ready = startingGuide ? (reduced || o.entry == 0) : dwell >= duration
            if ready && !choosing {
                if proposal != nil { closeSystem(); advanceAI() }
                else { takeOverSystem() }
            }
        }
        return !reduced || autoGuide
    }

    private func orderSystems() {
        let db = sky.planets
        listed = Array(db.hosts.indices)
        if alphabetical {
            listed.sort { db.hosts[$0].host.localizedStandardCompare(db.hosts[$1].host) == .orderedAscending }
        }
        page = (listed.firstIndex(of:world?.system ?? 0) ?? 0)/perPage
    }

    private func scrollSystems(_ p: CGPoint) {
        let u = (p.x-catalogSlider.minX)/max(1,catalogSlider.width)
        let next = max(0,min(pages-1,Int((u*CGFloat(pages-1)).rounded())))
        guard next != page else { return }
        page = next
        pulse(0.25)
        render()
    }

    private func closeSystem() {
        world = nil
        sky.system.host = nil
        focus = .overview
        directory = false
        drag = nil
        attended = 0
    }

    private func tapWorld(_ id: String, _ p: CGPoint) {
        guard let visit = world else { return }
        let o = sky.system
        if id != "worldZone" { takeOverSystem() }
        switch id {
        case "exitWorld","hostStar","worldField":
            let point = SIMD2<Float>(Float(p.x),Float(p.y))
            let action: SystemTap
            if id == "exitWorld" { action = focus == .overview ? .home : .overview }
            else if id == "hostStar" { action = .host }
            else {
                action = focus.tap(at:point,star:o.starCenter,radius:o.starHitRadius,planets:o.marks)
            }
            switch action {
            case .overview: showOrbits()
            case .host:
                focus = .host
                sky.globe.zoom = 1
                attended = 0
                engaged = false
                session.prefer(.portrait)
                engage("Host star")
            case .planet(let j): pickPlanet(j,close:true)
            case .home:
                exitEarly()
                closeSystem()
                travel(to:nil)
            }
        case "systems":
            directory.toggle()
            if directory { orderSystems() }
        case "sortSystems": alphabetical.toggle(); orderSystems()
        case "scrollSystems": scrollSystems(p)
        case "prevPage": page = max(0,page-1)
        case "nextPage": page = min(pages-1,page+1)
        case "worldZone": o.showZone.toggle(); if o.showZone { learn("Starlight",topic:.light) }
        default:
            if id.hasPrefix("planet_"),let i = Int(id.dropFirst(7)) {
                pickPlanet(i,close:zoomed || i == visit.planet)
            } else if id.hasPrefix("host_"),let i = Int(id.dropFirst(5)), sky.planets.hosts.indices.contains(i) {
                closeSystem()
                travel(to:sky.planets.starIndices[i])
                learn("System selected")
            }
        }
        render()
    }

    private var pool: TexturePool!
    private var direct: (stop: Stop, camera: Camera, orbit: Bool)?
    private var stop: Stop? { direct?.stop }
    private var dwell: Float = 0
    private var duration: Float { starPass != nil || spectralTour ? StarPass.duration : 8 }
    private var detailOpen = false
    private var inspector = false
    private var markers = true
    private var modal: Bool { settings || about || detailOpen }
    private var priorMode = 0
    private var indexTask: Task<DiscoveryIndex,Never>!
    private static let memoryKey = "guide.preferences.v1"
    private var session = SessionGuide.restore(UserDefaults.standard.data(forKey:Explorer.memoryKey)) {
        didSet {
            if oldValue.feedback != session.feedback {
                UserDefaults.standard.set(session.memory,forKey:Self.memoryKey)
            }
        }
    }
    private var eligible = 0
    private var searched = 0
    private var choosing = false
    private var currentPlan: StarPlan?
    // A manually selected star is the origin, never the first guided stop.
    private var startingGuide: Bool { autoGuide && currentPlan == nil && stop == nil }
    private var originStar: Int?
    private var paused = false
    private var attended: Float = 0
    private var engaged = false
    private var lastSignal = "No interaction yet"
    private var pendingStar: StarPlan?
    private var speed: Float = 1
    private var signalIndex: Int? { world.map { sky.planets.starIndices[$0.system] } ?? selected }
    private var activeTopic: Interest {
        if world != nil {
            if focus == .host { return identity?.spectrum.isEmpty == false ? .spectrum : .size }
            return .planets
        }
        if stop != nil { return stop?.plate == nil ? .distance : .light }
        if let plan = currentPlan { return plan.topic }
        if let i = selected, sky.planets.byStar[i] != nil { return .planets }
        if let type = identity?.spectrum, !type.isEmpty { return .spectrum }
        return .light
    }

    // MARK: - Session feedback

    private func learn(_ event: String, topic: Interest? = nil, index: Int? = nil,
                       accepted: Bool = true, strength: Double = 1) {
        let features = (index ?? signalIndex).map {
            DiscoveryIndex.row($0,stars:sky.stars,radii:sky.radii,simbad:sky.simbad,planets:sky.planets).features
        }
        let subject = topic ?? activeTopic
        session.record(subject,accepted:accepted,features:features,strength:strength)
        lastSignal = event+" · "+subject.rawValue
    }

    private func engage(_ event: String) {
        guard !engaged, signalIndex != nil || stop != nil else { return }
        engaged = true
        learn(event)
    }

    private func interruptGuide() {
        autoGuide = false
        manualCamera = true
        starPass = nil
        pendingStar = nil
        clearPlan()
    }

    private func exitEarly() {
        let early = dwell < StarPass.closeUp+0.9
        if !engaged, signalIndex != nil || stop != nil, (autoGuide ? early : attended < 1.8) {
            learn("Quick exit",accepted:false,strength:0.6)
            engaged = true
        }
    }
    private var manualCamera = false
    private var plans = [StarPlan]()
    private var proposal: StarPlan? { plans.first }
    private var previous: Recommendation.Kind?
    private var decision: Task<Void,Never>?
    private var autoGuide = false {
        didSet { if !autoGuide { paused = false } }
    }
    private var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    private func render() { (viewIfLoaded as? ZeroKitIOSCanvasView)?.requestRender(immediateWake:true) }

    // MARK: - Guide decisions

    private func suggest(_ i: Int, starting: Bool = false) {
        clearPlan()
        if !starting { session.stars.insert(i) }
        let state = session, guide = sky.guide, engine = guideEngine
        let previous = previous, spectrum = sky.simbad[sky.stars[i].id]?.spectrum ?? ""
        let task = indexTask!
        trace = GuideTrace()
        trace.name = "Searching catalog"
        choosing = true
        searched = 0
        eligible = 0
        decision = Task { [weak self] in
            let index = await task.value
            guard !Task.isCancelled else { return }
            let search = Task.detached(priority:.userInitiated) {
                index.search(from:i,session:state,pivot:Int.random(in:guide.stars.indices))
            }
            let match = await withTaskCancellationHandler(operation:{ await search.value },onCancel:{ search.cancel() })
            guard !Task.isCancelled, let self else { return }
            self.searched = index.rows.count
            self.eligible = match.eligible
            let ranked = match.options
            let explore = Int.random(in:0..<10) == 0 ? match.discovery : nil
            guard !ranked.isEmpty else {
                self.choosing = false
                self.trace.name = "Catalog explored"
                self.render()
                return
            }
            self.trace.begin(engine.rawValue,options:ranked.count,now:CACurrentMediaTime())
            @MainActor func order(_ scores: [Float]?, spatial: Bool? = nil) -> [StarPlan] {
                self.session.rankStars(ranked,scores:scores,from:i,catalog:guide.stars,
                    radii:self.sky.radii,simbad:self.sky.simbad,planets:self.sky.planets,
                    canShowSurface:true,spatial:spatial,index:index,explore:explore)
            }
            self.render()
            var scores: [Float]?, spatial: Bool?
            switch engine {
            case .rules: break
            case .parallax:
                let contexts = ranked.map { GuideFeatures.star(guide.stars[i],guide.stars[$0.index],$0,previous) }
                scores = await LocalGuide.shared.scores(contexts)
            case .apple:
                if let pick = await Intelligence.choose(star:guide.stars[i],spectrum:spectrum,options:ranked,previous:previous) {
                    scores = ranked.indices.map { $0 == pick.slot ? 2 : 0 }
                    spatial = !pick.compare
                }
            }
            guard !Task.isCancelled else { return }
            self.choosing = false
            self.plans = order(scores,spatial:spatial)
            if scores == nil && engine != .rules { self.trace.name = "Local fallback" }
            let target = self.proposal.map { guide.stars[$0.destination.index].id }
            let name = target.flatMap { self.sky.simbad[$0]?.title }
            self.trace.finish(name ?? self.proposal?.destination.action ?? "No match",now:CACurrentMediaTime())

            self.render()
        }
    }

    private func refreshGuide() {
        trace = GuideTrace()
        clearPlan()
        pendingStar = nil
        if let visit = world {
            if autoGuide { suggest(sky.planets.starIndices[visit.system]) }
        } else if let i = selected, stop == nil { suggest(i) }
        else if autoGuide && stop == nil { suggest(session.stars.min() ?? 0,starting:true) }
    }

    // MARK: - Camera and navigation

    private func move(to end: Camera, seconds: Float = 2.65) {
        mapFlight = MapFlight()
        dwell = 0
        if reduced { camera = end; flight = nil }
        else { flight = (camera,end,0,seconds) }
    }

    private func clearPlan() {
        decision?.cancel()
        choosing = false
        plans.removeAll()
        trace = GuideTrace()
        eligible = 0
        searched = 0
    }

    private var mapRadius: Float { [12,9,4][mode] }

    private func returnToMap() {
        guard let i = selected else { return }
        exitEarly()
        clearPlan()
        autoGuide = false
        manualCamera = true
        starPass = nil
        mapFlight = MapFlight()
        session.prefer(.pair)
        pullBackFromStar(i)
        render()
    }

    private func pullBackFromStar(_ i: Int) {
        flight = nil
        camera.focus = sky.stars[i].position
        surfaceWanted = false
        let radius = max(mapRadius,camera.radius)
        if reduced || surfacePhase == 0 {
            camera.radius = radius
            surfacePhase = 0
            pullback = nil
        } else {
            pullback = StarPullback(phase:surfacePhase,startRadius:camera.radius,endRadius:radius)
        }
    }

    private func travel(to index: Int?, via action: Recommendation? = nil) {
        clearPlan()
        if action == nil {
            interruptGuide()
            currentPlan = nil
            originStar = nil
        }
        if let index { sky.count = index >= limits[mode] ? limits[0] : limits[mode] }
        if index == nil { sky.count = limits[mode] }
        if index == nil { trace = GuideTrace() }
        // Direct selections take priority over a later, asynchronous comparison shot.
        manualCamera = index != nil && action == nil
        previous = action?.kind
        selected = index
        var end = camera
        end.focus = index.map { sky.stars[$0].position } ?? .zero
        end.radius = index == nil ? mapRadius : action?.radius ?? 0.65
        if let i = index, let visit = sky.planets.overview(for:i) {
            // A guided flight tracks the host before revealing its system.
            end.radius = mapRadius
            move(to:end,seconds:autoGuide ? 1.65 : 0.9)
            openSystem(visit)
        } else if autoGuide && index != nil {
            switch currentPlan?.shot {
            case .arc: end.yaw += 0.52; end.pitch = 0.26
            case .pair:
                if let originStar {
                    let delta = end.focus-sky.stars[originStar].position
                    let angle = atan2(delta.y,delta.x)-Float.pi/2-camera.yaw
                    end.yaw += atan2(sin(angle),cos(angle))
                    end.pitch = 0
                }
            default: end.pitch = -0.08
            }
            flyToStar(end,seconds:2.05)
        } else {
            move(to:end,seconds:manualCamera ? 1.05 : 2.65)
        }
        if let i = index {
            if autoGuide { suggest(i) } else { session.stars.insert(i) }
        }
    }

    private func flyToStar(_ end: Camera, seconds: Float) {
        guard sky.globe.profile != nil, !reduced, autoGuide else {
            // Moving to the next stop while paused still opens the selected surface.
            move(to:end,seconds:seconds)
            return
        }
        var wide = end
        wide.radius = mapRadius
        surfaceWanted = true
        starPass = StarPass(wideRadius:wide.radius,closeRadius:min(1.4,max(0.45,end.radius)),initialZoom:1)
        move(to:wide,seconds:seconds)
    }

    private func advanceAI() {
        if let target = direct?.stop {
            if let group = target.group, let i = sky.guide.clusters[group].members.first(where:{ !session.stars.contains($0) }) {
                let separation = simd_distance(sky.stars[i].position,sky.guide.clusters[group].center)
                pendingStar = StarPlan(destination:Recommendation(kind:.neighbor,index:i,distance:separation,metric:separation),
                                       topic:.distance,shot:.arc)
                originStar = nil
            }
            leaveTour()
            autoGuide = true
            if pendingStar == nil { suggest(session.stars.min() ?? 0,starting:true); return }
        }
        guard let plan = pendingStar ?? proposal else {
            if !choosing { finishStarPass(); interruptGuide() }
            return
        }
        if pendingStar == nil { originStar = selected }
        pendingStar = nil
        currentPlan = plan
        session.lastTopics = Array((session.lastTopics+[plan.topic]).suffix(3))
        speed = Float(1 - 0.16*min(1,max(-1,session.preference(plan.topic))))
        travel(to:plan.destination.index,via:plan.destination)
    }

    private func startExploration() {
        if autoGuide { paused.toggle(); return }
        if session.stars.count >= sky.stars.count { session.stars.removeAll() }
        autoGuide = true
        manualCamera = false
        mapFlight = MapFlight()
        currentPlan = nil
        originStar = nil
        dwell = 0
        speed = 1
        if stop != nil {
            if selected == nil { advanceAI(); return }
            leaveTour()
        }
        flight = nil
        guard let origin = signalIndex else {
            suggest(session.stars.min() ?? 0,starting:true)
            return
        }

        // Search during the short pullback, without recording a manual dismissal.
        if world != nil {
            sky.system.takeOverArrival()
        } else {
            pullBackFromStar(origin)
        }
        suggest(origin)
    }

    private func inspect(_ target: Stop, origin: SIMD2<Float>?) {
        autoGuide = false
        priorMode = mode
        direct = (target,camera,orbit)
        presentStop(target)
        sky.nebula.origin = origin
        if origin != nil { sky.count = limits[priorMode] }
        render()
    }

    private func leaveTour() {
        let restore = direct
        if stop != nil { mode = priorMode }
        direct = nil
        sky.nebula.transition = NebulaTransition()
        sky.cluster = nil
        sky.nebula.origin = nil
        sky.nebula.field = nil
        sky.nebula.image = nil
        sky.count = limits[mode]
        orbit = restore?.orbit ?? !reduced
        if let restore {
            manualCamera = false
            if restore.stop.plate != nil { camera = restore.camera; flight = nil }
            else { move(to:restore.camera) }
            render()
        } else { travel(to:nil) }
    }

    private func presentStop(_ current: Stop) {
        manualCamera = false
        clearPlan()
        trace = GuideTrace()
        sky.count = limits[0]
        sky.cluster = current.group
        sky.nebula.origin = nil
        sky.nebula.field = nil
        sky.nebula.image = nil
        selected = nil
        flight = nil
        dwell = 0
        sky.nebula.zoom = 1
        sky.nebula.departure = 0
        sky.nebula.transition = NebulaTransition()
        if reduced { sky.nebula.transition.finishOpening() }
        sky.nebula.time = 0
        sky.nebula.offset = .zero
        var end = camera
        switch current {
        case .cluster(let k):
            let c = sky.guide.clusters[k]
            end.focus = c.center
            end.radius = c.radius
            end.pitch = 0.3
            move(to:end)
        case .spectral(let i):
            selected = i
            session.stars.insert(i)
            end.focus = sky.stars[i].position
            end.radius = 0.65
            flyToStar(end,seconds:1.75)
        case .detail(_,let i):
            selected = i
            session.stars.insert(i)
            end.focus = sky.stars[i].position
            end.radius = 1.4
            flyToStar(end,seconds:2.05)
        case .photo(let i):
            sky.nebula.field = i
            sky.nebula.image = pool.texture(forKey:Plate.all[i].key)
        }
    }

    private func stepFlight(_ dt: Float) {
        if var f = flight {
            f.elapsed += dt
            let t = min(1,f.elapsed/f.duration)
            let s = t*t*(3-2*t)
            camera.focus = f.start.focus + s*(f.end.focus-f.start.focus)
            camera.yaw = f.start.yaw + s*(f.end.yaw-f.start.yaw)
            if orbit || selected != nil { camera.yaw += StarPass.drift*f.elapsed }
            camera.pitch = f.start.pitch + s*(f.end.pitch-f.start.pitch)
            camera.radius = exp(log(f.start.radius)*(1-s)+log(f.end.radius)*s)
            flight = t < 1 ? f : nil
        }
    }

    // MARK: - Frame updates

    var allowsIdleFrameRate: Bool {
        #if DEBUG
        if benchmark != nil { return false }
        #endif
        return orbit && !reduced && !modal && !directory && !autoGuide && !paused
            && selected == nil && world == nil && stop == nil && flight == nil
            && surfacePhase == 0 && !sky.nebula.transition.closing
            && !mapFlight.moving && mapFlight.midpoint == nil && drag == nil
    }

    func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
        #if DEBUG
        if let benchmark { return benchmark.running }
        #endif
        guard !modal, !paused else { return false }
        if sky.nebula.transition.closing {
            sky.nebula.transition.advance(dt)
            if reduced || sky.nebula.transition.atMarker { leaveTour() }
            return true
        }
        if !autoGuide && !directory && flight == nil &&
            (world != nil || onSurface || stop != nil) {
            attended += min(dt,0.1)
            if attended >= 6 { engage("Long look") }
        }
        if world != nil { return stepWorld(dt) }
        if startingGuide && pullback == nil {
            if !choosing { advanceAI() }
            return true
        }
        let tick = autoGuide && stop == nil ? dt*speed : dt
        let moving = mapFlight.moving
        if moving { mapFlight.advance(dt,camera:&camera,range:mapRadius,reduced:reduced) }
        let presenting = starPass != nil && flight == nil
        let transitioning = !presenting && surfacePhase != (onSurface ? 1 : 0)
        if let pass = starPass, presenting {
            if autoGuide {
                let time = min(dwell+tick,StarPass.duration)
                surfacePhase = pass.phase(at:time)
                let radius = pass.radius(phase:surfacePhase)
                camera.radius = time < StarPass.retreat ? min(camera.radius,radius) : radius
                sky.globe.zoom = pass.zoom(at:time)
                sky.globe.angles.x += dt*(currentPlan?.shot == .arc ? 0.32 : 0.19)*sky.globe.amount
            }
        } else if transitioning {
            if reduced { surfacePhase = onSurface ? 1 : 0 }
            else { surfacePhase = onSurface ? min(1,surfacePhase+dt/1.2) : StarPullback.advance(surfacePhase,by:dt) }
        }
        if let pullback {
            camera.radius = pullback.radius(at:surfacePhase)
            if surfacePhase == 0 { self.pullback = nil }
        }
        let animateGlobe = surfacePhase > 0 && !reduced
        if animateGlobe {
            sky.globe.time += dt

        }
        if flight != nil { stepFlight(dt); return true }
        let standalonePhoto = direct?.stop.plate != nil && !reduced && !manualCamera
        if standalonePhoto || autoGuide, stop?.plate != nil {
            sky.nebula.transition.advance(dt)
            if !reduced {
                sky.nebula.time += dt
                if autoGuide {
                    sky.nebula.departure = max(0,min(1,(dwell+dt-duration+1.2)/1.2))
                }
            }
        }
        if autoGuide {
            dwell += tick
            if dwell >= duration {
                advanceAI()
                return true
            }
        }
        let spin = stop == nil ? (orbit || selected != nil) : direct?.stop.group != nil
        if spin && !reduced && drag == nil && mapFlight.midpoint == nil && !moving {
            camera.yaw += dt*StarPass.drift
        }
        return moving || (spin && !reduced) || standalonePhoto || autoGuide || transitioning || animateGlobe
    }

    private func finishStarPass() {
        guard starPass != nil else { return }
        starPass = nil
        surfaceWanted = false
        manualCamera = true
    }

    // MARK: - Touch and gesture handling

    private lazy var feedback: UIImpactFeedbackGenerator = {
        if #available(iOS 17.5, *) {
            return UIImpactFeedbackGenerator(style: .soft, view: view)
        }
        return UIImpactFeedbackGenerator(style: .soft)
    }()
    private var lastPulse: TimeInterval = 0

    private func pulse(_ intensity: CGFloat = 0.4) {
        // Keep fast scrubbing tactile without buzzing on every page crossed.
        let now = CACurrentMediaTime()
        guard now - lastPulse >= 0.10 else { return }
        lastPulse = now
        feedback.impactOccurred(intensity: intensity)
    }

    func handleTap(id: String, pointPt: CGPoint) {
        guard !sky.nebula.transition.closing else { return }
        switch id {
        case "field", "scrollSystems", "benchmark", "endBenchmark": break
        case "novice" where !expert, "expert" where expert: break
        case "prevPage" where page == 0, "nextPage" where page == pages-1: break
        case "ai", "hostStar", "worldField", "surface": pulse(0.52)
        default: pulse()
        }
        switch id {
        #if DEBUG
        case "benchmark":
            benchmark = FrameBenchmark(count: sky.count, limits: limits)
            render()
            return
        case "endBenchmark":
            (viewIfLoaded as? ZeroKitIOSCanvasView)?.compositor.onGpuCompleted = nil
            if let benchmark { sky.count = benchmark.originalCount }
            benchmark = nil
            render()
            return
        #endif
        case "details":
            detailOpen.toggle()
            if detailOpen { learn("Details",topic:identity?.spectrum.isEmpty == false ? .spectrum : .distance) }
            render(); return
        case "simbad":
            if let i = selected,let url = URL(string:"https://simbad.cds.unistra.fr/simbad/sim-id?Ident=Gaia+DR3+\(sky.stars[i].id)") {
                UIApplication.shared.open(url)
            }
            return
        case "ai": startExploration(); render(); return
        case "inspector": inspector.toggle(); render(); return
        case "recenter": interruptGuide(); travel(to:nil); settings = false; render(); return
        case "settings": inspector = false; settings.toggle(); about = false; focusPicker = false; drag = nil; render(); return
        case "info": about.toggle(); render(); return
        case "novice","expert": expert = id == "expert"; render(); return
        case "debug": debug.toggle(); render(); return
        case "markers": markers.toggle(); render(); return
        case "interest": focusPicker.toggle(); render(); return
        case "guideEngine","resetGuide":
            if id == "guideEngine" {
                guideEngine = guideEngine.next
            } else {
                session = SessionGuide()
                UserDefaults.standard.removeObject(forKey:Self.memoryKey)
                lastSignal = "Memory cleared"
                attended = 0
                engaged = true
                eligible = 0
                searched = 0
                if let i = selected { session.stars.insert(i) }
                previous = nil
                comparison = nil
                lastPlanet = nil
            }
            refreshGuide()
            render()
            return
        case "filter":
            mode = (mode+2)%limits.count
            sky.count = limits[mode]
            travel(to:nil)
            render()
            return
        default: break
        }
        if focusPicker, id.hasPrefix("focus_"), let focus = Interest(rawValue:String(id.dropFirst(6))) {
            focusPicker = false
            if session.focus != focus {
                session.focus = focus
                refreshGuide()
            }
            render()
            return
        }
        if world != nil { tapWorld(id,pointPt); return }
        if id.hasPrefix("poi"),let i = Int(id.dropFirst(3)), (0..<6).contains(i) {
            interruptGuide()
            let start = sky.nebula.markers.first { $0.index == i-2 }?.center
            inspect(i < 2 ? .cluster(i) : .photo(i-2),origin:start)
            learn("Map marker")
            return
        }
        switch id {
        case "surface":
            if surfaceWanted { returnToMap(); return }
            guard let i = selected else { return }
            manualCamera = true
            mapFlight = MapFlight()
            session.prefer(.portrait)
            learn("Reopened star",topic:sky.radii[i] == nil ? activeTopic : .size)
            interruptGuide()
            surfaceWanted = true
            pullback = nil
            if surfacePhase == 0 { sky.globe.zoom = 1 }
            camera.focus = sky.stars[i].position
            flight = nil
        case "home":
            exitEarly()
            interruptGuide()
            // Keep the photo texture and the original camera until the marker takes over.
            if !reduced, stop?.plate != nil, sky.nebula.origin != nil, !sky.nebula.transition.atMarker {
                drag = nil
                sky.nebula.transition.close()
                render()
            } else {
                leaveTour()
            }
        case "field":
            if spectralTour { settleSurfaceFlight() }
            if onSurface {
                pulse()
                returnToMap()
                return
            }
            if stop?.plate != nil {
                pulse()
                interruptGuide()
                engage("Photo zoom")
                sky.nebula.zoom = sky.nebula.zoom > 1 ? 1 : 1.65
                sky.nebula.transition.finishOpening()
                sky.nebula.departure = 0
                break
            }
            let point = SIMD2<Float>(Float(pointPt.x),Float(pointPt.y))
            if stop == nil, !surfaceWanted, let i = selected, sky.globe.profile != nil,
               let current = sky.frame.project(sky.stars[i]), simd_distance(point,current) < 17 {
                handleTap(id:"surface",pointPt:pointPt)
                return
            }
            let index: Int?
            if let k = sky.cluster {
                let hits = sky.guide.clusters[k].members.compactMap { i -> (Int,Float)? in
                    guard let p = sky.frame.project(sky.stars[i]) else { return nil }
                    return (i,simd_distance(p,point))
                }
                index = hits.filter{$0.1 <= 16}.min{$0.1 < $1.1}?.0
            } else {
                index = sky.frame.pick(point,stars:sky.stars[..<sky.count])
            }
            if let i = index {
                pulse(0.52)
                if stop != nil { direct = nil; sky.cluster = nil; mode = 0 }
                travel(to:i)
                learn("Star selected",strength:0.6)
            }
        default: break
        }
    }

    // A user manipulating the globe during approach takes control at the destination.
    private func settleSurfaceFlight() {
        guard surfaceWanted,let f = flight else { return }
        camera = f.end
        flight = nil
    }

    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        guard !sky.nebula.transition.closing else { return false }
        feedback.prepare()
        guard !modal else { return false }
        if directory {
            guard catalogSlider.insetBy(dx:-10,dy:-16).contains(pointPt) else { return false }
            drag = pointPt
            scrollSystems(pointPt)
            return true
        }
        guard !modal, field.contains(pointPt) else { return false }
        // ZeroKit forwards each touch before the pinch recognizer crosses its threshold.
        if world != nil && (drag != nil || sky.system.camera.midpoint != nil) {
            drag = nil
            return false
        }
        drag = pointPt
        return true
    }
    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval) {
        guard let old = drag else { return }
        if directory { scrollSystems(pointPt);return }
        if world != nil {
            let d = SIMD2<Float>(Float(pointPt.x-old.x),Float(pointPt.y-old.y))*0.009
            guard sky.system.camera.midpoint == nil else { return }
            takeOverSystem()
            engage(focus == .host ? "Rotation" : "Orbit drag")
            sky.system.camera.manual = true
            if focus == .host { sky.globe.angles += SIMD2(d.x,-d.y) }
            else if zoomed { sky.system.rotation += d }
            else {
                sky.system.yaw += d.x
                sky.system.tilt = min(1,max(0.33,sky.system.tilt+d.y))
            }
            drag = pointPt
            render()
            return
        }
        if autoGuide { interruptGuide() }
        manualCamera = true
        starPass = nil
        settleSurfaceFlight()
        if onSurface {
            engage("Rotation")
            sky.globe.angles.x += Float(pointPt.x-old.x)*0.008
            sky.globe.angles.y -= Float(pointPt.y-old.y)*0.008
            camera.yaw -= Float(pointPt.x-old.x)*0.0014
            drag = pointPt
            return
        }
        if stop?.plate != nil {
            let delta = SIMD2<Float>(Float(pointPt.x-old.x),Float(pointPt.y-old.y))*0.003
            sky.nebula.offset = simd_clamp(sky.nebula.offset-delta,SIMD2(repeating:-0.55),SIMD2(repeating:0.55))
            sky.nebula.transition.finishOpening()
            sky.nebula.departure = 0
            drag = pointPt
            return
        }
        flight = nil
        let delta = SIMD2<Float>(Float(pointPt.x-old.x), Float(pointPt.y-old.y))
        if stop == nil && selected == nil {
            camera.look(by: delta)
        } else {
            // Keep the selected object at the pivot during an orbital drag.
            camera.yaw -= delta.x * 0.006
            camera.pitch = min(1.54, max(-1.54, camera.pitch + delta.y * 0.006))
        }
        drag = pointPt
    }
    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) { drag = nil }
    func shouldAllowPinch(at pointPt: CGPoint) -> Bool { !modal && !directory && field.contains(pointPt) }
    func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {
        drag = nil
        if ended {
            consumePinch = false
            mapFlight.end()
            if world != nil { sky.system.camera.end() }
            return
        }
        if began {
            consumePinch = false
            surfacePinch = SurfacePinch()
        }
        guard !consumePinch, !sky.nebula.transition.closing else { return }
        if world != nil {
            let o = sky.system
            let point = SIMD2<Float>(Float(centerPt.x),Float(centerPt.y))
            if focus == .host {
                if !began && surfacePinch.update(zoom:&sky.globe.zoom,factor:exp2(delta*1.55)) {
                    consumePinch = true
                    pulse()
                    showOrbits()
                }
                render()
                return
            }
            if began { o.camera.begin(at:point); return }
            takeOverSystem()
            engage("Orbit zoom")
            if o.camera.pinch(by:exp2(delta*1.55),at:point,center:o.center,extent:o.extent,
                              portrait:zoomed,maximum:o.host?.maxZoom ?? 2.4) {
                pulse()
                focus = .overview
                session.prefer(.system)
            }
            render()
            return
        }
        let point = SIMD2<Float>(Float(centerPt.x), Float(centerPt.y))
        if began {
            if stop?.plate == nil { mapFlight.begin(at: point) }
            return
        }
        if autoGuide { interruptGuide() }
        manualCamera = true
        starPass = nil
        settleSurfaceFlight()
        if onSurface {
            if delta > 0 { engage("Surface zoom") }
            if surfacePinch.update(zoom:&sky.globe.zoom,factor:exp2(delta*1.55)) {
                consumePinch = true
                pulse()
                returnToMap()
            }
            return
        }
        if stop?.plate != nil {
            engage("Photo zoom")
            sky.nebula.zoom = min(3,max(0.55,sky.nebula.zoom*exp2(delta*1.55)))
            sky.nebula.transition.finishOpening()
            sky.nebula.departure = 0
            return
        }
        flight = nil
        pullback = nil
        let screen = sky.frame.screen
        if stop == nil {
            mapFlight.transform(logScale: delta * 1.55, at: point,
                                screen: [screen.x, screen.y], camera: &camera)
        } else {
            if let previous = mapFlight.midpoint {
                camera.pan(by: point - previous, width: screen.x)
                mapFlight.begin(at: point)
            }
            camera.radius = min(360,max(0.06,camera.radius*exp2(-delta*1.55)))
        }
    }

    // MARK: - ZeroKit scene

    func buildScene(ctx: RenderContext, viewportPt size: CGSize, safeArea: UIEdgeInsets, scale: Float,
                    isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
        let w = size.width, h = size.height
        sky.frame = camera.frame(width: Float(w),height: Float(h),scale: 1)
        ctx.clearColor = [0.003,0.005,0.009,1]
        let top = safeArea.top+8, bottom = h-safeArea.bottom-12
        let white = SIMD4<Float>(0.97,0.98,1,1)
        let ice = SIMD4<Float>(0.66,0.83,0.91,1)
        let secondary = SIMD4<Float>(0.64,0.67,0.71,1)
        let ink = SIMD4<Float>(0.025,0.06,0.11,1)
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ font: CGFloat,
                   _ color: SIMD4<Float>, _ role: FontRole = .regular, width: CGFloat? = nil) {
            _ = ctx.drawText(text,xPt: Float(x),yPt: Float(y),role: role,sizePt: font,color: color,
                             maxWidthPt: width ?? w-x-16,layer: .overlay)
        }
        func fittedSize(_ text: String,_ size: CGFloat,_ role: FontRole, width: CGFloat) -> CGFloat {
            let measured = ctx.atlas.measureWidth(text:text,role:role,sizePt:size)
            return min(size,max(9,size*(width-3)/max(1,measured)))
        }
        func fitted(_ text: String,_ x: CGFloat,_ y: CGFloat,_ size: CGFloat,_ color: SIMD4<Float>,
                    _ role: FontRole, width: CGFloat) {
            label(text,x,y,fittedSize(text,size,role,width:width),color,role,width:width)
        }
        typealias Tint = SIMD4<Float>
        let line = Tint(1,1,1,0.17), dark = Tint(0.026,0.032,0.043,0.98)
        let margin: CGFloat = 24
        let controlY = bottom-50
        func symbol(_ name:String,_ x:CGFloat,_ y:CGFloat,_ pt:CGFloat,_ tint:Tint) {
            _ = ctx.drawSymbol(name,centerXPt:Float(x),centerYPt:Float(y),pointSize:pt,color:tint,layer:.overlay)
        }
        func hit(_ id:String,_ title:String,_ rect:CGRect) {
            ctx.registerHit(HitRegion(id:id,rectPt:rect,zOrder:21,label:title))
        }
        func surface(_ rect:CGRect,_ radius:Float) {
            ctx.addRect(rect,radiusPt:radius,fill:dark,border:line,borderWidthPt:0.5,layer:.overlay)
        }
        func rule(_ y:CGFloat) {
            ctx.addRect(CGRect(x:margin,y:y,width:w-2*margin,height:0.6),fill:line,layer:.overlay)
        }
        func button(_ id:String,_ title:String,_ icon:String,_ rect:CGRect,primary:Bool = false,iconSize:CGFloat = 18) {
            let press = pressedID == id
            let color = primary ? ink : press ? ice : white
            if primary || press || icon.isEmpty {
                let fill: Tint = primary ? (press ? ice : white) : Tint(1,1,1,press ? 0.19 : 0.08)
                ctx.addRect(rect,radiusPt:Float(rect.height/2),fill:fill,layer:.overlay)
            }
            if icon.isEmpty {
                let natural: CGFloat = primary ? 15 : 14
                let measure = ctx.atlas.measureWidth(text:title,role:.semibold,sizePt:natural)
                let font = min(natural,natural*(rect.width-24)/max(1,measure))
                let width = ctx.atlas.measureWidth(text:title,role:.semibold,sizePt:font)
                label(title,rect.midX-width/2,rect.midY-font*0.65,font,color,.semibold,width:width+4)
            } else { symbol(icon,rect.midX,rect.midY,iconSize,color) }
            hit(id,title,rect)
        }
        func icon(_ id:String,_ title:String,_ name:String,_ x:CGFloat,_ y:CGFloat) {
            button(id,title,name,CGRect(x:x,y:y,width:46,height:46))
        }
        func shade(_ y:CGFloat) {
            ctx.addRect(CGRect(x:0,y:y-92,width:w,height:102),fill:[0.006,0.009,0.014,0],
                        fillBottom:[0.006,0.009,0.014,0.96],layer:.cardOverlays)
            ctx.addRect(CGRect(x:0,y:y+10,width:w,height:h-y),fill:[0.006,0.009,0.014,0.96],layer:.cardOverlays)
        }
        func row(_ id:String,_ name:String,_ glyph:String,_ y:CGFloat,_ height:CGFloat,
                 _ value:String = "",toggle:Bool? = nil) {
            let rect = CGRect(x:14,y:y,width:w-28,height:height)
            if pressedID == id { ctx.addRect(rect,radiusPt:12,fill:[1,1,1,0.08],layer:.overlay) }
            symbol(glyph,36,rect.midY,16,ice)
            let space:CGFloat = toggle != nil ? 90 : value.isEmpty ? 62 : min(w*0.46,178)
            fitted(name,61,rect.midY-10,15,white,.medium,width:w-61-space)
            if let toggle {
                let bar = CGRect(x:w-68,y:rect.midY-12,width:42,height:24)
                ctx.addRect(bar,radiusPt:12,fill:toggle ? white : [0.2,0.23,0.25,1],layer:.overlay)
                ctx.addRect(CGRect(x:bar.minX+(toggle ? 21 : 3),y:bar.minY+3,width:18,height:18),
                            radiusPt:9,fill:toggle ? dark : white,layer:.overlay)
            } else {
                if !value.isEmpty {
                    let len = min(space-50,ctx.atlas.measureWidth(text:value,role:.medium,sizePt:13)+3)
                    fitted(value,w-49-len,rect.midY-8,13,secondary,.medium,width:len)
                }
                symbol("chevron.right",w-32,rect.midY,11,secondary)
            }
            hit(id,name+" "+(toggle.map { $0 ? "on" : "off" } ?? value),rect)
        }
        func section(_ text:String,_ y:CGFloat) {
            label(text,margin,y,11,ice,.monoMedium)
        }
        func heading(_ title:String,_ id:String) {
            ctx.addRect(CGRect(x:0,y:0,width:w,height:h),fill:[0.014,0.018,0.025,0.96],layer:.cardOverlays)
            label(title,margin,top+6,25,white,.semibold)
            icon(id,"Close","xmark",w-60,top)
            rule(top+57)
        }
        let names = sky.guide.clusters.map(\.title) + Plate.all.map(\.title)
        let centers = sky.guide.clusters.map(\.center) + Plate.all.map(\.center)
        let unit = expert ? " ly" : " light-years"
        func range(_ i:Int) -> String { "≈ "+simd_length(centers[i]).lightYears.decimal(0) }
        sky.nebula.markers.removeAll(keepingCapacity:true)
        #if DEBUG
        if let benchmark, let canvas = viewIfLoaded as? ZeroKitIOSCanvasView {
            benchmark.advance(canvas, now: CACurrentMediaTime())
            if let scene = benchmark.current {
                // Hold the view and text constant while varying the point count and glass pass.
                sky.frame = Camera().frame(width: Float(w), height: Float(h), scale: 1)
                sky.count = scene.count
                let panel = CGRect(x: 12, y: bottom-142, width: w-24, height: 140)
                if scene.panel == .sky {
                    hit("endBenchmark","Cancel benchmark",CGRect(x:w-60,y:top,width:46,height:46))
                    return
                }
                if scene.panel == .glass {
                    ctx.addLiquidGlass(panel,radiusPt:30,tint:[0.026,0.052,0.088,0.24],
                                       border:[0.76,0.88,1,0.25],borderWidthPt:0.65,strength:0.6,opacity:0.54)
                } else {
                    surface(panel,30)
                }
                section("METAL   /   ZEROKIT",bottom-114)
                label("Measuring frames…",margin,bottom-82,23,white,.medium)
                icon("endBenchmark","Cancel benchmark","xmark",w-60,top)
            } else {
                sky.count = benchmark.originalCount
                heading("Frame benchmark","endBenchmark")
                section("CPU P50 / P95   ·   GPU P95   ·   STEP P95",top+80)
                let spacing = min(58,(bottom-top-196)/5)
                for (i,result) in benchmark.results.enumerated() {
                    let y = top+109+CGFloat(i/2)*spacing
                    let metric = i % 2 == 1
                    fitted(result,margin,y+(metric ? spacing*0.44 : 0),metric ? 13 : 14,
                           metric ? ice : white,.mono,width:w-48)
                }
                let y = top+109+5*spacing
                fitted(benchmark.status,margin,y,13,white,.medium,width:w-48)
                fitted("120 samples per scene · ms · — unavailable",margin,y+23,12,secondary,.regular,width:w-48)
                fitted("Step measures time between scene builds.",margin,y+43,12,secondary,.regular,width:w-48)
            }
            return
        }
        #endif
        if settings {
            if inspector {
                heading("AI Inspector","inspector")
                let start = top+79
                let dy = min(42,(bottom-start-136)/14)
                func number(_ count: Int) -> String { count.formatted(.number.locale(Locale(identifier:"en_US"))) }
                let duration = trace.milliseconds.map { "  ·  \($0) ms" } ?? ""
                let plan = pendingStar ?? proposal
                let target = plan.map { sky.stars[$0.destination.index] }
                let name = target.map { sky.simbad[$0.id]?.title ?? "Gaia \($0.id)" } ?? "—"
                let action = plan.map { plan in
                    let shot = sky.planets.byStar[plan.destination.index] == nil ? plan.shot : .system
                    return plan.topic.rawValue+"  ·  "+shot.rawValue
                } ?? "—"
                let facts = [("Catalog",number(sky.stars.count)),("Last scan",number(searched)),
                    ("Unvisited candidates",number(eligible)),("Shortlist",String(trace.options)),
                    ("Scorer",trace.name+duration),("Next star",name),("Topic & camera",action),
                    ("Stars visited",number(session.stars.count)),
                    ("Local feedback",number(session.feedback)+(session.feedback == 1 ? " signal" : " signals")),
                    ("LinUCB updates",number(session.policy.updates)),("Last signal",lastSignal)]
                section("ON DEVICE   /   DISCOVERY",start)
                for (j,pair) in facts.enumerated() {
                    let yy = start+dy*CGFloat(j+1)+(j >= 7 ? dy : 0)
                    if j == 7 { section("LEARNING",yy-dy) }
                    fitted(pair.0,margin,yy,14,secondary,.regular,width:w*0.42-20)
                    fitted(pair.1,w*0.45,yy,14,white,.medium,width:w*0.55-margin)
                }
                let interests = Interest.allCases.filter { $0 != .adaptive }
                let summary = interests.map { $0.rawValue+" "+String(format:"%+.2f",session.affinity($0)) }
                fitted(summary.prefix(3).joined(separator:"   "),margin,start+dy*13,13,ice,.mono,width:w-48)
                fitted(summary.suffix(2).joined(separator:"   "),margin,start+dy*13+20,13,ice,.mono,width:w-48)
                fitted("Only aggregate preferences persist on this device.",margin,bottom-84,13,secondary,.regular,width:w-48)
                button("resetGuide","Clear learned preferences","",CGRect(x:24,y:bottom-54,width:w-48,height:48))
                return
            }
            if focusPicker {
                heading("Guide focus","interest")
                section("THIS SESSION",top+83)
                let start = top+112
                let height = min(75,(bottom-start-77)/CGFloat(Interest.allCases.count))
                for (i,focus) in Interest.allCases.enumerated() {
                    let yy = start+CGFloat(i)*height, active = session.focus == focus
                    let rect = CGRect(x:14,y:yy,width:w-28,height:height)
                    if active {
                        ctx.addRect(rect,radiusPt:16,fill:[0.64,0.86,1,0.10],layer:.overlay)
                        symbol("checkmark",w-43,rect.midY,15,ice)
                    }
                    label(focus.rawValue,30,rect.midY-21,16,active ? ice : white,.semibold)
                    fitted(focus.hint,30,rect.midY+4,13,secondary,.regular,width:w-94)
                    hit("focus_"+focus.rawValue,focus.rawValue+(active ? " selected" : "")+". "+focus.hint,rect)
                }
                let yy = start+CGFloat(Interest.allCases.count)*height+18
                fitted("Choices and skips stay on this device.",margin,yy,13,secondary,.regular,width:w-48)
                fitted("Clear learned preferences in AI Inspector.",margin,yy+18,13,secondary,.regular,width:w-48)
                return
            }
            if about {
                heading("Data & credits","info")
                let lines = ["ESA Gaia / DPAC · Gaia Collaboration","Catalogue of Nearby Stars (2021)",
                    "GAVO · gcns.main · XYZ and solar distances",
                    "Clusters · gcns.hyacob · A&A 649, A6",
                    "Hubble photos · original stars only",
                    "Gaia DR3 · GSP-Phot radius estimates","Color based on BP − RP or spectral type.",
                    "Simulated surfaces and nebula depth.",
                    "NASA periods and eccentricities when available.",
                    "Dashed circles indicate unknown eccentricity.",
                    "Viewing angles and starting positions are illustrative.",
                    "ESA / NASA Hubble · photo credits on images",
                    "Depth effect inspired by Gaia Web · ejtaal","CDS/SIMBAD · Oct 28, 2026 · ODbL 1.0",
                    "Wenger et al. (2000) · phanerozoic/SIMBAD","NASA Exoplanet Archive · PSCompPars",
                    "Habitable zone model · Kopparapu et al. (2014)","Sizes compare radii. Views are not to scale.",
                    "Missing data shown as — or Size unknown.","ZeroKit · Oskar Groth / Cindori",
                    "Google FunctionGemma 270M · LoRA","ai.google.dev/gemma/terms"]
                let dy = min(27,(bottom-top-86)/CGFloat(lines.count))
                for (i,t) in lines.enumerated() {
                    fitted(t,margin,top+80+CGFloat(i)*dy,14, i == 0 ? white : secondary,.regular,width:w-48)
                }
                return
            }
            heading("Settings","settings")
            #if DEBUG
            if selected == nil && world == nil && stop == nil && !autoGuide && flight == nil &&
                sky.globe.amount == 0 && sky.nebula.field == nil {
                icon("benchmark","Run frame benchmark","speedometer",w-110,top)
            }
            #endif
            let y = top+80
            let dy = min(58,(bottom-y-178)/8)
            section("DETAIL LEVEL",y)
            let segment = CGRect(x:22,y:y+27,width:w-44,height:48)
            ctx.addRect(segment,radiusPt:24,fill:[1,1,1,0.08],layer:.overlay)
            for i in 0...1 {
                let x = segment.minX+CGFloat(i)*segment.width/2
                let rect = CGRect(x:x,y:segment.minY,width:segment.width/2,height:48)
                let active = (i == 1) == expert
                let title = i == 0 ? "Novice" : "Expert"
                if active { ctx.addRect(rect.insetBy(dx:3,dy:3),radiusPt:21,fill:white,layer:.overlay) }
                let length = ctx.atlas.measureWidth(text:title,role:.semibold,sizePt:15)
                label(title,rect.midX-length/2,rect.midY-10,15,active ? ink : secondary,.semibold)
                hit(i == 0 ? "novice":"expert",title+(active ? " selected" : ""),rect)
            }
            fitted(expert ? "Detailed measurements, spectra and orbits." : "Distances and sizes relative to Earth or the Sun.",
                   margin,y+87,13,secondary,.regular,width:w-48)
            var cursorY = y+120
            if stop == nil && world == nil {
                row("recenter","Recenter map","location",cursorY,dy)
                cursorY += dy
                row("filter","Map range","scope",cursorY,dy,["All","98"+unit,"33"+unit][mode])
                cursorY += dy
            }
            row("markers","Map markers","mappin.and.ellipse",cursorY,dy,toggle:markers)
            cursorY += dy
            rule(cursorY+7)
            cursorY += 24
            let engineName = guideEngine == .parallax ? "Parallax AI" : guideEngine == .apple ? "Apple Intelligence" : "Local rules"
            row("guideEngine","Guide","sparkles",cursorY,dy,engineName)
            row("interest","Guide focus","scope",cursorY+dy,dy,session.focus.rawValue)
            row("debug","Performance & AI","waveform.path.ecg",cursorY+2*dy,dy,toggle:debug)
            row("info","Data & credits","info.circle",cursorY+3*dy,dy)
            row("inspector","AI Inspector","cpu",cursorY+4*dy,dy)
            section("PARALLAX AI    /    0.9",bottom-20)
            return
        }
        if directory, let visit = world {
            let db = sky.planets
            heading("Systems","systems")
            let start = top+72
            let base = bottom-88
            surface(CGRect(x:15,y:start,width:w-30,height:bottom-start),25)
            label("Exoplanets",32,start+16,21,white,.medium)
            label("\(db.hosts.count) stars   /   \(db.count) planets",32,start+46,11,ice,.monoMedium)
            button("sortSystems",alphabetical ? "A–Z  ↻" : "Distance ↻","",CGRect(x:w-135,y:start+12,width:102,height:44))
            let rowHeight = (base-start-82)/CGFloat(perPage)
            for k in 0..<perPage {
                let j = page*perPage+k
                guard listed.indices.contains(j) else { break }
                let n = listed[j], info = db.hosts[n]
                let yy = start+78+CGFloat(k)*rowHeight
                let row = CGRect(x:23,y:yy,width:w-46,height:rowHeight)
                if visit.system == n { ctx.addRect(row,radiusPt:12,fill:[0.18,0.64,0.81,0.13],layer:.overlay) }
                let count = info.planets.count
                fitted(info.host,33,row.midY-18,16,white,.semibold,width:w-(expert ? 164 : 204))
                label(count == 1 ? "1 planet" : "\(count) planets",33,row.midY+3,12,secondary)
                let dist = sky.stars[db.starIndices[n]].pc.lightYears.decimal(expert ? 2 : 0)
                let distanceWidth: CGFloat = expert ? 98 : 138
                fitted(dist+unit+" ›",w-28-distanceWidth,row.midY-9,12,ice,.medium,width:distanceWidth)
                ctx.registerHit(HitRegion(id:"host_\(n)",rectPt:row,zOrder:21,label:info.host))
            }
            catalogSlider = CGRect(x:35,y:base+7,width:w-70,height:4)
            ctx.addRect(catalogSlider,radiusPt:2,fill:[0.21,0.32,0.47,1],layer:.overlay)
            let dx = CGFloat(page)*catalogSlider.width/CGFloat(max(1,pages-1))
            ctx.addRect(CGRect(x:26+dx,y:base,width:18,height:18),radiusPt:9,fill:ice,layer:.overlay)
            ctx.registerHit(HitRegion(id:"scrollSystems",rectPt:catalogSlider.insetBy(dx:-10,dy:-12),zOrder:21,label:"Browse systems"))
            button("prevPage","Previous page","chevron.left",CGRect(x:28,y:base+29,width:45,height:45))
            button("nextPage","Next page","chevron.right",CGRect(x:w-73,y:base+29,width:45,height:45))
            label("PAGE  \(page+1) / \(pages)",w/2-51,base+44,12,secondary,.mono)
            return
        }
        if detailOpen {
            heading("Star details","details")
            let y = top+68
            let height = min(585,bottom-y)
            surface(CGRect(x:14,y:y,width:w-28,height:height),22)
            if detailOpen, let i = selected {
                let s = sky.stars[i], a = sky.measurements[i]
                let compact = height < 490
                label("GAIA EDR3  ·  \(s.id)",32,y+16,12,ice,.monoMedium)
                let title = identity?.title ?? "Gaia source"
                fitted(title,32,y+35,23,white,.bold,width:w-64)
                label(s.pc.lightYears.decimal(3)+" light-years",32,y+65,16,white,.medium)
                var rows: [(String,String)] = []
                if let object = identity {
                    label("CDS/SIMBAD   ·   OFFLINE",32,y+97,10,ice,.monoMedium)
                    fitted(object.classification+"  ·  "+object.code,32,y+114,14,white,.medium,width:w-64)
                    if object.identifier != object.title && object.identifier != "NAME "+object.alias {
                        rows.append(("Designation",object.identifier))
                    }
                    rows.append(("Spectral type",object.spectrum.isEmpty ? "—" : object.spectrum))
                } else {
                    label("No unique SIMBAD match.",32,y+101,12,secondary)
                }
                rows.append(("Gaia radius · GSP-Phot",readout.size(sky.radii[i],star:true)))
                rows += [
                    ("Median distance",s.pc.decimal(3)+" pc"),
                    ("16–84% interval",(a.low*1000).lightYears.decimal(3)+" – "+(a.high*1000).lightYears.decimal(3)+" ly"),
                    ("Parallax",a.parallax.decimal(3)+" ± "+a.error.decimal(3)+" mas"),
                    ("Proper motion",a.motion.decimal(2)+" mas/yr"),
                    ("Right ascension",a.ra.decimal(5)+"°"),
                    ("Declination",a.dec.decimal(5)+"°"),
                    ("G magnitude",s.g.decimal(3)),
                    ("BP − RP index",(s.bp-s.rp).decimal(3))]
                let footer: CGFloat = compact ? 87 : 108
                let step = (height-145-footer)/CGFloat(rows.count)
                for (j,pair) in rows.enumerated() {
                    let yy = y+145+CGFloat(j)*step
                    let font: CGFloat = w < 360 ? 10 : (w < 385 ? 11 : 12)
                    label(pair.0,32,yy,font,secondary)
                    let available = w-74-ctx.atlas.measureWidth(text:pair.0,role:.regular,sizePt:font)
                    let length = ctx.atlas.measureWidth(text:pair.1,role:.monoMedium,sizePt:font)
                    let column = min(available,length+3)
                    fitted(pair.1,w-32-column,yy,font,white,.monoMedium,width:column)
                }
                let yy = y+height-footer
                label("J2016.0  ·  mas = milliarcsecond",32,yy,11,secondary)
                if !compact {
                    let ref = identity?.reference ?? ""
                    label(ref.isEmpty ? "CDS/SIMBAD   ·   snapshot Oct 28, 2026" : "Spectral ref.  ·  "+ref,32,yy+18,11,secondary)
                }
                button("simbad","Open SIMBAD online  ↗","",CGRect(x:30,y:y+height-60,width:w-60,height:44))
            }
            return
        }
        let skyMap = world == nil && stop == nil
        ctx.addRect(CGRect(x:0,y:0,width:w,height:top+85),fill:[0.005,0.008,0.012,skyMap ? 0.42 : 0.94],
                    fillBottom:[0.005,0.008,0.012,0],layer:.cardOverlays)
        let photo = stop?.plate
        let settingsRect = CGRect(x:12,y:top,width:46,height:46)
        button("settings","Settings","slider.horizontal.3",settingsRect,iconSize:15)
        // Center the visible capitals on the controls, excluding the font's descenders.
        let title = "P A R A L L A X   A I"
        let titleX: CGFloat = 63
        let titleWidth = w-titleX-115
        let titleSize = fittedSize(title,13,.semibold,width:titleWidth)
        let font = ctx.atlas.font(role:.semibold,sizePt:titleSize)
        let titleY = settingsRect.midY + CTFontGetCapHeight(font)/2 - CTFontGetAscent(font)
        label(title,titleX,titleY,titleSize,white,.semibold,width:titleWidth)
        if world != nil && !autoGuide && focus == .overview {
            icon("systems","Systems","list.bullet",w-110,top)
        }
        if world != nil || stop != nil || selected != nil {
            let destination = world != nil && focus != .overview ? "system" : "map"
            icon(world == nil ? "home" : "exitWorld","Close and return to " + destination,"xmark",w-60,top)
        }
        func aiButton() {
            let title = autoGuide ? (paused ? "Resume exploration" : "Pause") :
                (selected == nil && stop == nil && world == nil ? "Explore with AI" : "Explore from here")
            button("ai",title,"",CGRect(x:24,y:controlY,width:w-48,height:50),primary:true)
        }
        func diagnostics(_ y:CGFloat) {
            guard debug, let canvas = viewIfLoaded as? ZeroKitIOSCanvasView else { return }
            let now = CACurrentMediaTime()
            if now-sampledAt > 0.5 {
                sampledAt = now
                projected = sky.projectedSources()
                let m = canvas.lastMetrics
                let time = m.gpuTimingValid ? String(format:"GPU %.1f ms",m.gpuExecMs) : String(format:"CPU %.1f ms",m.cpuEncodeMs)
                debugText = "\(Int(canvas.currentFPS.rounded())) FPS    \(time)    \(m.drawCalls) draws    Views \(canvas.explorerViewCount)"
            }
            let hud = CGRect(x:15,y:y,width:min(w-30,340),height:102)
            ctx.addRect(hud,radiusPt:12,fill:[0.008,0.017,0.023,0.9],layer:.overlay)
            let count = sky.submittedCount
            let fieldStats = photo != nil ? "Hubble photo · \(count) map points sent" :
                "Gaia  \(projected) in view / \(count) sent"
            let time = trace.milliseconds.map { "\($0) ms" } ?? "—"
            let topic = world != nil ? (comparison?.1.rawValue.capitalized ?? "Planets") : proposal?.topic.rawValue ?? session.focus.rawValue
            let shot = world != nil ? (focus != .overview ? "Portrait" : "System") :
                starPass != nil ? "Star tour" : manualCamera ? "Manual" : proposal?.shot.rawValue ?? "Map"
            let signals = session.feedback == 1 ? "1 signal" : "\(session.feedback) signals"
            let strings = [debugText,fieldStats,"AI  "+trace.name+"   /   "+time,
                           trace.options == 0 ? "No decision yet" : "\(trace.options) actions  →  "+trace.result,
                           topic+"   /   "+shot+"   /   "+signals]
            for (j,text) in strings.enumerated() {
                fitted(text,27,y+9+CGFloat(j)*17,11,j < 2 ? white : ice,.monoMedium,width:hud.width-24)
            }
        }
        func progress(_ amount:CGFloat,_ y:CGFloat,_ total:Int = 1,_ current:Int = 0) {
            let width = (w-48)/CGFloat(total)
            for i in 0..<total {
                let x = margin+CGFloat(i)*width
                let length = width-3
                let fraction = i < current ? 1 : i == current ? max(0,min(1,amount)) : 0
                ctx.addRect(CGRect(x:x,y:y,width:length,height:2),fill:line,layer:.overlay)
                ctx.addRect(CGRect(x:x,y:y,width:length*fraction,height:2),fill:white,layer:.overlay)
            }
        }
        func starSummary(_ i:Int, _ title:String, _ allowDetails:Bool, at cardY: CGFloat) {
            let x = margin
            let star = sky.stars[i]
            section(title,cardY)
            let name = identity?.title ?? sky.system.host?.host ?? (expert ? "Gaia EDR3  \(star.id)" : "Gaia source")
            fitted(name,x,cardY+19,30,white,.medium,width:w-(allowDetails ? 100 : 48))
            if allowDetails { icon("details","Gaia and SIMBAD details","chevron.right",w-64,cardY+17) }
            let size = readout.size(sky.radii[i],star:true)
            fitted(size+"    ·    "+readout.distance(star.pc),x,cardY+60,16,white,.regular,width:w-48)
            if expert {
                let code = identity?.spectrum ?? ""
                let type = code.isEmpty ? "" : code+"   ·   "
                let values = "G "+star.g.decimal()+"   BP−RP "+(star.bp-star.rp).decimal()
                fitted(type+values,x,cardY+86,13,ice,.mono,width:w-48)
            }
        }
        if let visit = world,let host = sky.system.host {
            let db = sky.planets, o = sky.system
            let star = sky.stars[db.starIndices[visit.system]]
            let p = host.planets[visit.planet]
            let skyTop = top+53
            let hasPlanets = host.planets.count>1 || !p.orbital
            let card = controlY - (expert ? 181 : 133) - (hasPlanets ? 48 : 0)
            field = CGRect(x:0,y:skyTop,width:w,height:max(80,card-skyTop-26))
            let scene = debug ? field.inset(by:UIEdgeInsets(top:min(104,field.height*0.3),left:0,bottom:0,right:0)) : field
            o.center = SIMD2<Float>(Float(w*0.5),Float(scene.midY))
            o.extent = Float(min(w*0.45,scene.height*0.51))
            o.portraitRadius = Float(min(w*0.38,scene.height*0.39))
            o.layout(width:Float(w),height:Float(h),projection:sky.frame.project(star))
            if let arrival = o.guidedArrival, arrival.entry < 0.6 {
                ctx.registerHit(HitRegion(id:"worldField",rectPt:field,role:.image,label:"Approaching "+host.host))
                let ring = CGRect(x:CGFloat(o.starCenter.x)-18,y:CGFloat(o.starCenter.y)-18,width:36,height:36)
                if field.contains(ring), o.starHitRadius > 0, arrival.zoom < 0.3 {
                    ctx.addRect(ring,radiusPt:18,fill:.zero,border:ice,borderWidthPt:1.2,
                                opacity:1-arrival.zoom/0.3,layer:.overlay)
                }
                shade(card-22)
                starSummary(o.starIndex,arrival.zoom > 0 ? "SIMULATED SURFACE" : "APPROACHING",false,at:card)
                progress(CGFloat(dwell/duration),card-49)
                aiButton()
                diagnostics(skyTop)
                return
            }
            if focus == .host {
                let y = controlY - (expert ? 154 : 120)
                field = CGRect(x:0,y:skyTop,width:w,height:y-skyTop-18)
                ctx.registerHit(HitRegion(id:"worldField",rectPt:field,role:.image,
                    label:host.host+", tap to return to the system"))
                let panel = CGRect(x:10,y:y-18,width:w-20,height:bottom-y+30)
                ctx.addLiquidGlass(panel,radiusPt:30,tint:[0.026,0.052,0.088,0.24],
                                   border:[0.76,0.88,1,0.25],borderWidthPt:0.65,strength:0.6,opacity:0.54)
                starSummary(o.starIndex,expert ? "GAIA   /   SIMULATED SURFACE" : "SIMULATED SURFACE",expert,at:y)
                if let info = identity?.classification {
                    fitted(info,margin,y+(expert ? 117 : 89),14,ice,.medium,width:w-48)
                }
                diagnostics(skyTop)
                aiButton()
                return
            }
            let sceneLabel = zoomed ? p.name+", tap to return to the system" : "System "+host.host
            ctx.registerHit(HitRegion(id:"worldField",rectPt:field,role:.image,label:sceneLabel))
            var occupied = [CGRect]()
            if !zoomed && o.focus<0.2 && o.hostFocus<0.2 && o.entry>0.85 {
                occupied.append(CGRect(x:CGFloat(o.starCenter.x)-28,y:CGFloat(o.starCenter.y)-28,width:56,height:56))
                occupied += o.marks.map { CGRect(x:CGFloat($0.1.x)-14,y:CGFloat($0.1.y)-14,width:28,height:28) }
                for (i,pos) in o.marks.sorted(by: { $0.0 == visit.planet && $1.0 != visit.planet }) {
                    let mark = CGRect(x:CGFloat(pos.x)-22,y:CGFloat(pos.y)-22,width:44,height:44)
                    if !field.contains(mark) { continue }
                    let key = host.planets[i].name
                    let positions: [CGPoint] = [CGPoint(x:0,y:-27),CGPoint(x:0,y:27),CGPoint(x:27,y:0),CGPoint(x:-27,y:0)]
                    for offset in positions {
                        let l = CGRect(x:mark.midX-9+offset.x,y:mark.midY-9+offset.y,width:19,height:18)
                        guard !occupied.contains(where:{$0.intersects(l)}), field.contains(l) else { continue }
                        label(String(key.suffix(1)),l.minX+5,l.minY,12,i == visit.planet ? ice:white,.monoMedium)
                        occupied.append(l)
                        break
                    }
                }
            }
            shade(card-22)
            func value(_ v:Double?) -> String {
                guard let v else { return "—" }
                return String(format:v < 0.01 ? "%.4g" : v < 1 ? "%.3f" : "%.2f",v)
            }
            if !zoomed,o.entry > 0.85,let zone = host.zone,host.scale(zone.upperBound)>0.13,
               host.scale(zone.lowerBound)<1.13,host.fastest != nil {
                let text = o.showZone ? "●  Modeled habitable zone" : "Show habitable zone"
                label(text,margin,card-30,12,[0.56,0.88,0.76,1],.medium)
                hit("worldZone",text,CGRect(x:17,y:card-45,width:209,height:44))
            }
            let caption: String
            if zoomed { caption = "EXOPLANET   /   SIMULATED SURFACE" }
            else if !p.orbital { caption = "ORBIT DATA INCOMPLETE" }
            else if p.eccentricity == nil { caption = "DASHED ORBIT   /   SHAPE UNKNOWN" }
            else if p.eccentricity == 0 { caption = "SIMULATED ORBIT   /   CIRCULAR" }
            else { caption = "SIMULATED ORBIT   /   ELLIPTICAL" }
            section(caption,card)
            fitted(p.name,margin,card+18,31,white,.medium,width:w-96)
            icon("hostStar","View star "+host.host,"sun.max",w-67,card+12)
            fitted(readout.size(p.radius,star:false)+"    ·    "+readout.distance(star.pc),margin,card+61,16,white,.regular,width:w-48)
            var focusText = "Discovered in \(p.year)  ·  "+p.technique
            var glyph = "sparkles"
            if let (before,lens) = comparison {
                let a = value(lens == .radius ? before.radius : before.flux)
                let b = value(lens == .radius ? p.radius : p.flux)
                let metric = lens == .radius ? "Radius" : expert ? "Incident flux" : "Starlight"
                if expert {
                    focusText = metric+" vs "+before.name+"   "+a+" → "+b+" × Earth"
                } else if let x = lens == .radius ? before.radius : before.flux,
                          let y = lens == .radius ? p.radius : p.flux, x > 0 {
                    let change = (y-x)/x*100
                    let magnitude = abs(change)
                    let amount = magnitude < 1 ? "Under 1%" : String(format:"%.0f%%",magnitude)
                    let direction = lens == .radius ? (change > 0 ? "larger in radius" : "smaller in radius") :
                        (change > 0 ? "more starlight" : "less starlight")
                    focusText = change == 0 ? "Same "+metric.lowercased()+" as "+before.name :
                        amount+" "+direction+" than "+before.name
                }
                glyph = lens == .radius ? "circle.dotted" : "sun.max"
            } else if let f = p.flux, session.preference(.light) > 0 || p.period == nil {
                focusText = "Starlight received   "+value(f)+" × Earth"
                glyph = "sun.max"
            } else if let year = p.period {
                focusText = "One orbit takes "+value(year)+" Earth days"
                glyph = "arrow.triangle.2.circlepath"
            }
            if !zoomed {
                if p.orbital && p.eccentricity == nil {
                    focusText = "Circular guide only · eccentricity unavailable"
                    glyph = "circle.dotted"
                } else if let separation = o.simulatedSeparation, let path = p.path,
                          path.e > 0, p.method != "Imaging" {
                    let speed = path.speedKMPerSecond(distance:separation)
                    let length = expert ? String(format:"%.5g au",separation) :
                        String(format:"%.3g million km",separation*OrbitPath.kmPerAU/1e6)
                    focusText = (expert ? "Separation   " : "From star   ")+length+"    ·    "+String(format:"%.1f km/s",speed)
                    glyph = "scope"
                } else if !p.orbital {
                    focusText = "No path shown · missing period or orbital size"
                }
            }
            symbol(glyph,margin+8,card+101,13,ice)
            fitted(focusText,margin+25,card+92,14,ice,.medium,width:w-73)
            if expert {
                let origin = "NASA PSCompPars"
                fitted(p.technique+"  ·  "+String(p.year)+"   /   "+origin,margin,card+120,12,secondary,.medium,width:w-48)
                let eccentricity = p.eccentricity.map { String(format:"%.6g",$0) } ?? "—"
                let orbit = "P "+value(p.period)+" d   a "+value(p.axis)+" au   e "+eccentricity+"   Flux "+value(p.flux)+" × Earth"
                fitted(orbit,margin,card+142,12,secondary,.mono,width:w-48)
            }
            if hasPlanets {
                let dy = controlY-54
                let span = min(48,(w-32)/CGFloat(host.planets.count))
                for (j,q) in host.planets.enumerated() {
                    let x = 16+CGFloat(j)*span
                    let r = CGRect(x:x,y:dy,width:span,height:44)
                    if j == visit.planet { ctx.addRect(r.insetBy(dx:2,dy:3),radiusPt:17,fill:[1,1,1,0.15],layer:.overlay) }
                    label(String(q.name.suffix(1)),r.midX-5,dy+10,16,j == visit.planet ? white : secondary,.monoMedium)
                    hit("planet_\(j)",q.name,r)
                }
            }
            if autoGuide { progress(CGFloat(dwell/duration),card-49) }
            aiButton()
            diagnostics(skyTop)
            return
        }
        let cardY: CGFloat
        if direct != nil {
            cardY = controlY - (photo.map { 108 + CGFloat($0.credit.count)*15 } ?? 92)
        } else {
            cardY = controlY - (selected == nil ? 102 : expert ? 154 : 120)
        }
        field = CGRect(x:0,y:top+53,width:w,height:cardY-top-64)
        let portrait = debug ? field.inset(by:UIEdgeInsets(top:min(104,field.height*0.3),left:0,bottom:0,right:0)) : field
        sky.globe.centerY = Float(portrait.midY/h)
        sky.globe.radius = Float(min(w*0.364,portrait.height*0.37)/w)
        let fieldLabel = photo == nil ? "3D Gaia map" : "Hubble image, tap to zoom"
        let showDistance = mapFlight.navigated && stop == nil && !onSurface && !autoGuide
        let solarDistance = showDistance ? readout.solarDistance(sky.frame.solarDistancePC) : ""
        let sceneLabel = onSurface ? "Simulated surface, drag to rotate or tap to return to the map" :
            (showDistance ? fieldLabel + ", " + solarDistance : fieldLabel)
        ctx.registerHit(HitRegion(id:"field",rectPt:field,role:.image,label:sceneLabel))
        var reserved = [CGRect]()
        let debugY = top + (showDistance ? 88 : 52)
        if showDistance {
            let rect = CGRect(x: 14, y: top + 46, width: w - 28, height: 34)
            reserved.append(rect)
            ctx.addRect(rect, radiusPt: 12, fill: [0.008,0.017,0.023,0.78], layer: .overlay)
            fitted(solarDistance,margin,rect.minY+9,13,ice,.monoMedium,width:w-2*margin)
        }
        if debug { reserved.append(CGRect(x:12,y:debugY,width:w-24,height:102)) }
        let ringAlpha = StarPullback.ringOpacity(amount:sky.globe.amount)
        if ringAlpha > 0, let i = selected, let p = sky.frame.project(sky.stars[i]) {
            let radius = CGFloat(16+6*(1-ringAlpha))
            let rect = CGRect(x:CGFloat(p.x)-radius,y:CGFloat(p.y)-radius,width:radius*2,height:radius*2)
            if field.contains(rect) {
                reserved.append(rect.insetBy(dx:-6,dy:-6))
                ctx.addRect(rect,radiusPt:Float(radius),fill:.zero,border:ice,borderWidthPt:1.2,
                            opacity:ringAlpha,layer:.overlay)
            }
        }
        if stop == nil {
            if markers && !autoGuide && surfacePhase == 0 && !surfaceWanted {
                var occupied = reserved
                for i in Array(centers.indices.dropFirst(2)) + [0,1] {
                    guard let p = sky.frame.project(centers[i]) else { continue }
                    let anchor = CGPoint(x:CGFloat(p.x),y:CGFloat(p.y))
                    let isPhoto = i >= 2
                    let gap: CGFloat = isPhoto ? 37 : 6
                    let width: CGFloat = 135
                    let left = anchor.x + gap + width > w-6
                    let rect = CGRect(x:left ? anchor.x-gap-width : anchor.x+gap,
                                      y:anchor.y-21,width:width,height:42)
                    let hit = rect.union(CGRect(x:anchor.x-22,y:anchor.y-22,width:44,height:44))
                    guard field.contains(hit),!occupied.contains(where:{$0.intersects(hit)}) else { continue }
                    occupied.append(hit)
                    if isPhoto,let texture = pool.texture(forKey:Plate.all[i-2].key) {
                        let center = p / SIMD2<Float>(Float(w),Float(h))
                        sky.nebula.markers.append(.init(index:i-2,image:texture,center:center))
                    } else {
                        ctx.addRect(CGRect(x:anchor.x-5,y:anchor.y-5,width:10,height:10),radiusPt:5,
                                    fill:.zero,border:ice,borderWidthPt:1.5,layer:.overlay)
                    }
                    ctx.addRect(rect,radiusPt:12,fill:[0.012,0.026,0.054,0.76],layer:.overlay)
                    let tx = rect.minX + (left ? 9 : 12)
                    label(names[i],tx,anchor.y-16,13,white,.semibold,width:119)
                    fitted(range(i)+unit,tx,anchor.y+1,11,ice,expert ? .mono : .medium,width:115)
                    ctx.registerHit(HitRegion(id:"poi\(i)",rectPt:hit,zOrder:15,label:names[i]))
                }
            }
        }

        if skyMap {
            // Keep the live Gaia pass visible through the HUD, including below the controls.
            let panel = CGRect(x:10,y:cardY-18,width:w-20,height:bottom-cardY+30)
            ctx.addLiquidGlass(panel,radiusPt:30,tint:[0.026,0.052,0.088,0.24],
                               border:[0.76,0.88,1,0.25],borderWidthPt:0.65,strength:0.6,opacity:0.54)
        } else { shade(cardY) }
        let x = margin
        diagnostics(debugY)
        if let stop {
            switch stop {
            case .cluster(let k):
                let group = sky.guide.clusters[k]
                section("STAR CLUSTER",cardY)
                label(group.title,x,cardY+20,29,white,.medium)
                let distance = readout.distance(simd_length(group.center))
                fitted("≈ "+distance+"   ·   \(group.members.count) likely members",x,cardY+65,15,secondary,.regular,width:w-48)
            case .spectral(let i), .detail(_,let i):
                let context = spectralTour ? (expert ? "SPECTRAL TOUR" : "STAR COLORS") : "CLUSTER"
                starSummary(i,context+(surfaceWanted ? "   ·   SIMULATED SURFACE" : "   ·   SKY MAP"),expert,at:cardY)
            case .photo(let i):
                let plate = Plate.all[i]
                sky.nebula.centerY = Float(field.midY/h)
                if sky.nebula.image == nil {
                    sky.nebula.image = pool.texture(forKey:plate.key)
                    if sky.nebula.image == nil, let url = Bundle.main.url(forResource:plate.key,withExtension:"jpg") {
                        pool.requestImage(url:url,key:plate.key,maxPixelSize:1500)
                    }
                }
                section("HUBBLE   ·   SIMULATED DEPTH",cardY)
                let title = plate.title+(expert ? "   "+plate.target : "")+"   ·   ≈ \(plate.ly) "+(expert ? "ly" : "light-years")
                fitted(title,x,cardY+20,23,white,.medium,width:w-48)
                fitted(plate.note,x,cardY+56,14,white,.regular,width:w-48)
                label(plate.key+"  ·  CC BY 4.0",x,cardY+84,11,ice,.monoMedium)
                for (j,text) in plate.credit.enumerated() {
                    fitted(text,x,cardY+101+CGFloat(j)*15,12,secondary,.regular,width:w-48)
                }
            }
            if autoGuide { progress(CGFloat(dwell/duration),cardY-18) }
            aiButton()
            return
        }
        if let i = selected {
            let line = surfaceWanted ? "SIMULATED SURFACE" : "SKY MAP"
            let title = expert ? "GAIA   /   "+line : line
            starSummary(i,title,expert,at:cardY)
            let star = sky.stars[i]
            var fact = identity?.classification ?? ""
            if autoGuide, let plan = currentPlan, let originStar {
                let before = sky.stars[originStar]
                let distance = simd_distance(before.position,star.position)
                let separation = readout.distance(distance)+" from the previous star"
                switch plan.topic {
                case .size:
                    if let a = sky.radii[originStar], let b = sky.radii[i] {
                        fact = "Radius   "+readout.size(a,star:true)+"  →  "+readout.size(b,star:true)
                    }
                case .light:
                    let a = before.bp-before.rp, b = star.bp-star.rp
                    if a.isFinite && b.isFinite {
                        fact = b > a ? "Redder than the previous star" : b < a ? "Bluer than the previous star" : "Same color index as the previous star"
                    } else { fact = separation }
                case .spectrum:
                    if let type = identity?.spectrum, !type.isEmpty, expert { fact = "Spectral type   "+type+"   ·   SIMBAD" }
                case .distance: fact = separation
                default: break
                }
            }
            if fact.isEmpty && !expert && surfaceWanted {
                if sky.globe.profile?.basis == "BP−RP" { fact = "Color based on Gaia photometry" }
                else if sky.globe.profile?.basis == "NEUTRAL" { fact = "No measured color available" }
            }
            if !fact.isEmpty { fitted(fact,x,cardY+(expert ? 117 : 89),14,ice,.medium,width:w-48) }
            if autoGuide { progress(CGFloat(dwell/duration),cardY-14) }
            aiButton()
        } else {
            section(expert ? "GAIA EDR3   /   GCNS" : "SKY MAP",cardY)
            fitted(autoGuide ? "Finding a star…" : "Solar neighborhood",x,cardY+18,31,white,.medium,width:w-48)
            let count = sky.stars.count.formatted(.number.locale(Locale(identifier:"en_US")))
            let visible = sky.count.formatted(.number.locale(Locale(identifier:"en_US")))
            let reach = mode == 0 ? "Full catalog" : visible+" in range"
            fitted(count+" objects    ·    "+reach,x,cardY+62,15,secondary,.regular,width:w-48)
            aiButton()
        }
    }
}
