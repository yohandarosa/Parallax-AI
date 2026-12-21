import Metal

final class Sky {
    let stars: [Source]
    private let buffer: MTLBuffer
    private let pipeline: MTLRenderPipelineState
    var frame = Camera().frame(width: 1,height: 1,scale: 1)
    var count: Int
    var cluster: Int?
    let nebula: Nebula
    let globe: Photosphere
    let planets: PlanetCatalog
    let system: Orrery
    let radii: StellarRadii
    let measurements: [Astrometry]
    let simbad: SimbadIndex
    private let membership: MTLBuffer
    let guide: Guide

    init(device: MTLDevice) throws {
        guard let file = Bundle.main.url(forResource: "GCNS", withExtension: "bin")
        else { throw CocoaError(.fileNoSuchFile) }
        guard let astro = Bundle.main.url(forResource:"Astrometry",withExtension:"bin") else { throw CocoaError(.fileNoSuchFile) }
        guard let identities = Bundle.main.url(forResource:"SIMBAD",withExtension:"bin") else { throw CocoaError(.fileNoSuchFile) }
        simbad = try SimbadIndex(identities)
        measurements = try Astrometry.read(astro)
        let catalog = try Source.load(file)
        guard let radiusURL = Bundle.main.url(forResource:"Radii",withExtension:"bin") else { throw CocoaError(.fileNoSuchFile) }
        radii = try StellarRadii(radiusURL,count:catalog.count)
        guard let url = Bundle.main.url(forResource:"Clusters",withExtension:"csv")
        else { throw CocoaError(.fileNoSuchFile) }
        guard let nasa = Bundle.main.url(forResource:"Planets",withExtension:"json") else { throw CocoaError(.fileNoSuchFile) }
        planets = try PlanetCatalog(nasa,stars:catalog)
        let groups = try Cluster.read(url,stars:catalog)
        guide = Guide(stars:catalog,clusters:groups,stops:SpectralStop.tour(stars:catalog,simbad:simbad))
        var mask = [UInt8](repeating:0,count:catalog.count)
        for k in groups.indices { for i in groups[k].members { mask[i] = UInt8(k+1) } }
        guard let tags = device.makeBuffer(bytes:mask,length:mask.count)
        else { throw CocoaError(.fileReadTooLarge) }
        membership = tags
        stars = catalog
        count = catalog.count
        // The catalogue stays resident. A camera move only changes the frame uniforms.
        guard let storage = catalog.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        else { throw CocoaError(.fileReadTooLarge) }
        buffer = storage
        let options = MTLCompileOptions()
        options.fastMathEnabled = false // Missing magnitudes are NaNs.
        let library = try device.makeLibrary(source: Self.shader + Nebula.shader + Photosphere.shader + Orrery.shader, options: options)
        globe = try Photosphere(device:device,library:library)
        system = try Orrery(device:device,library:library,sun:globe)
        nebula = try Nebula(device:device,library:library)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "projectStar")
        desc.fragmentFunction = library.makeFunction(name: "starLight")
        let attachment = desc.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .zero
        attachment.destinationAlphaBlendFactor = .one
        pipeline = try device.makeRenderPipelineState(descriptor: desc)
    }

    // Keep exactly the same Gaia background while pulling back from an existing star.
    var submittedCount: Int { count }

    // Count projected point centres in the viewport. Diagnostic only, sampled twice per second.
    func projectedSources() -> Int {
        let planetary = system.host != nil
        if !planetary, nebula.field != nil, nebula.origin == nil || nebula.progress >= 1 { return 0 }
        let width = frame.screen.x, height = frame.screen.y
        var n = 0
        for i in 0..<submittedCount {
            if planetary && system.starIndex == i { continue }
            if let p = frame.project(stars[i]), p.x >= 0, p.y >= 0, p.x < width, p.y < height { n += 1 }
        }
        return n
    }

    func draw(_ encoder: MTLRenderCommandEncoder, _ size: SIMD2<Float>) -> Int {
        let factor = size.x / frame.screen.x
        let planetary = system.host != nil
        let layers = planetary ? 0 : nebula.draw(encoder,size:size,scale:factor)
        let fade: Float = nebula.field == nil ? 1 : (nebula.origin == nil ? 0 : 1-nebula.progress)
        guard fade > 0 else { return layers }
        var uniforms = frame
        uniforms.forward.w = planetary ? Float(system.starIndex+1) : 0
        uniforms.right.w = planetary ? 0 : Float((cluster ?? -1)+1)
        // Preserve the parallax of faint catalog sources behind a close-up.
        let brightness = fade*(1-0.34*globe.amount)
        let t: Float = planetary ? system.transition.pullback : 0
        uniforms.up.w = brightness + (0.31-brightness)*t
        uniforms.eye.w = submittedCount == stars.count ? 1 : 0
        uniforms.screen = [size.x,size.y,size.x*1.05,factor]
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer,offset: 0,index: 0)
        encoder.setVertexBytes(&uniforms,length: MemoryLayout<Frame>.stride,index: 1)
        encoder.setVertexBuffer(membership,offset:0,index:2)
        encoder.drawPrimitives(type: .point,vertexStart: 0,vertexCount: submittedCount)
        if planetary { return 1+system.draw(encoder,size:size,factor:factor) }
        return layers+1+globe.draw(encoder,size:size)
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Star { uint2 id; float x,y,z,kpc,g,bp,rp,pad; };
    struct Frame { float4 eye,right,up,forward,screen; };
    struct Point {
        float4 clip [[position]];
        float diameter [[point_size]];
        float3 tint;
        float energy;
    };
    vertex Point projectStar(uint i [[vertex_id]],device const Star* stars [[buffer(0)]],
                             constant Frame& f [[buffer(1)]], device const uchar* tags [[buffer(2)]]) {
        Star s = stars[i];
        float3 v = float3(s.x,s.y,s.z) - f.eye.xyz;
        float z = dot(v,f.forward.xyz);
        Point p;
        p.clip = float4(2*dot(v,f.right.xyz)*f.screen.z/f.screen.x,
                        2*dot(v,f.up.xyz)*f.screen.z/f.screen.y + 0.1f*z,0.5f*z,z);
        if (z <= 0.001f || f.forward.w == float(i+1)) p.clip = float4(2,2,2,1);
        // Plot symbols, not physical sizes. G is always the observed Gaia magnitude.
        float b = isfinite(s.g) ? saturate((18.0f-s.g)/14.0f) : 0.0f;
        float proximity = 1.0f/(1.0f+max(z,0.0f)*0.45f);
        p.diameter = f.screen.w*(2.5f+14*b*b+25*proximity);
        p.energy = 0.28f + 1.7f*b + 1.2f*proximity;
        if (f.eye.w > 0) {
            float density = smoothstep(5.0f,55.0f,z);
            p.diameter *= 1.0f - 0.62f*density;
            p.energy *= 1.0f - 0.60f*density;
        }
        p.tint = float3(1);
        if (isfinite(s.bp) && isfinite(s.rp)) {
            float c = s.bp-s.rp;
            float3 cool = mix(float3(0.38,0.64,1),float3(0.95,0.98,1),smoothstep(-0.2f,1.3f,c));
            p.tint = mix(cool,float3(1,0.49,0.28),smoothstep(1.3f,4.0f,c));
        }
        if (f.right.w > 0) {
            if (float(tags[i]) == f.right.w) {
                p.diameter = f.screen.w*(8.0f+16*b*b+15*proximity);
                p.energy = 1.25f + 1.8f*b;
            } else {
                p.energy *= 0.075f;
            }
        }
        if (f.forward.w == 0) p.energy *= smoothstep(0.001f,0.07f,z);
        p.energy *= f.up.w;
        return p;
    }
    fragment float4 starLight(Point p [[stage_in]], float2 uv [[point_coord]]) {
        float2 xy = 2*uv-1;
        float r2 = dot(xy,xy);
        float light = exp(-24*r2) + 0.135f*exp(-5*r2);
        return float4(light*p.energy*p.tint,0);
    }
    """
}
