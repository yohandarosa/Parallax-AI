import Metal
import simd

/// Schematic view. All coordinates here are in screen points, not Gaia parsecs.
final class Orrery {
    private let pipeline: MTLRenderPipelineState
    let sun: Photosphere
    private var placement: StarDisc?
    var hostFocus: Float = 0
    var transition: SystemTransition { SystemTransition(progress:entry*(1-hostFocus)) }
    private(set) var starHitRadius: Float = 0
    var host: PlanetHost?
    var starIndex = 0
    var index = 0
    var days = 0.0
    var clock: Float = 0
    var tilt: Float = 0.68
    var yaw: Float = 0
    var camera = SystemCamera()
    var rotation = SIMD2<Float>.zero
    var focus: Float = 0
    var entry: Float = 1
    var guidedArrival: GuidedArrival?
    private var interruptedDisc: StarDisc?

    func beginArrival(guided: Bool, reduced: Bool) {
        entry = reduced ? 1 : 0
        guidedArrival = guided && !reduced ? GuidedArrival() : nil
        interruptedDisc = nil
    }

    func takeOverArrival() {
        guard guidedArrival != nil else { return }
        if entry == 0 { interruptedDisc = placement }
        guidedArrival = nil
    }

    var showZone = true
    private(set) var starCenter = SIMD2<Float>.zero
    private(set) var simulatedSeparation: Double?
    var center = SIMD2<Float>.zero
    var extent: Float = 1
    var portraitRadius: Float = 1
    private var bodies = [Body]()
    private var tracks = [Body]()
    private(set) var marks = [(Int,SIMD2<Float>)]()

    init(device: MTLDevice, library: MTLLibrary, sun: Photosphere) throws {
        self.sun = sun
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name:"orbitVertex")
        d.fragmentFunction = library.makeFunction(name:"orbitFragment")
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.sourceAlphaBlendFactor = .zero
        a.destinationAlphaBlendFactor = .one
        pipeline = try device.makeRenderPipelineState(descriptor:d)
    }

    private struct Body {
        // position, radius and alpha. mode < 0 is an orbit or a zone.
        var disc, params, light, color: SIMD4<Float>
    }

    func layout(width: Float,height: Float, projection: SIMD2<Float>?) {
        tracks.removeAll(keepingCapacity:true)
        bodies.removeAll(keepingCapacity:true)
        marks.removeAll(keepingCapacity:true)
        guard let host else { return }
        let mix = focus*focus*(3-2*focus)
        let reveal = transition
        let scale = (0.06+0.94*SystemTransition(progress:entry).pullback) * SystemTransition(progress:1-hostFocus).orbitScale
        let zoom = camera.system.scale
        let outer = extent*zoom*scale
        let opacity = reveal.planets*(1-mix)
        let axis = Float(-0.49)
        let c = cos(axis), s = sin(axis)
        let viewport = SIMD2(width,height)
        let fieldAU = host.frameRadius
        let pixelsPerAU = fieldAU > 0 ? outer/Float(fieldAU) : 0
        var focalPoint = center + camera.system.offset
        if let single = host.centeredPath {
            let frame = OrbitProjection(path:single,focus:.zero,radius:extent*zoom,yaw:yaw,tilt:tilt,angle:axis)
            focalPoint -= frame.center
        }
        let inner = host.planets.compactMap { $0.path?.periapsis }.min()
        let clearance = inner.map { Float($0)*pixelsPerAU*tilt } ?? extent*zoom
        let starRadius = camera.starRadius(extent:extent,clearance:clearance)
        let overview = StarDisc(center:focalPoint/viewport,radius:starRadius/width,amount:1)
        let portrait = StarDisc(center:center/viewport,radius:portraitRadius*sun.zoom/width,amount:1)
        let pose = SystemTransition(progress:1-hostFocus).disc(from:portrait,to:overview)
        let arrival = SystemTransition(progress:entry)
        let point = guidedArrival?.hostDisc(projection:projection.map { $0/viewport },
                                             center:center/viewport,radius:portraitRadius*0.32/width)
            ?? interruptedDisc ?? StarDisc(center:[0.5,0.45],radius:0.008,amount:0)
        let disc = arrival.disc(from:point,to:pose)
        if entry == 1 { interruptedDisc = nil }
        placement = StarDisc(center:disc.center,radius:disc.radius,amount:disc.amount*(1-mix))
        starHitRadius = disc.radius*width
        let origin = disc.center * viewport
        starCenter = origin
        simulatedSeparation = nil
        if showZone, let zone = host.zone,fieldAU > 0 {
            let lo = Float(zone.lowerBound)*pixelsPerAU
            let hi = Float(zone.upperBound)*pixelsPerAU
            if lo < 1.13*outer && hi > 0.13*outer {
                let alpha = reveal.zone*(1-mix)
                tracks.append(Body(disc:[origin.x,origin.y,min(hi,1.13*outer),alpha],
                                   params:[-2,tilt,c,s],light:[lo,0,0,0],color:.zero))
            }
        }
        for (i,p) in host.planets.enumerated() {
            let active = i == index
            var point = origin
            var light = SIMD2<Float>(-0.8,-0.5)
            // No epoch or periastron orientation is supplied. This is a relative simulation.
            if let path = p.path {
                let phase = Double(i)*0.381966 + 0.77
                let anomaly = path.anomaly(days:days,offset:phase)
                let radius = Float(path.axis)*pixelsPerAU
                let shape = OrbitProjection(path:path,focus:origin,radius:radius,yaw:yaw,tilt:tilt,angle:axis)
                let alpha = reveal.rings*(1-mix)
                tracks.append(Body(disc:[shape.center.x,shape.center.y,radius,alpha],
                                   params:[-1,tilt,c,s],light:[0,active ? 1:0,path.eccentricity == nil ? 1:0,0],
                                   color:shape.inverse))
                point = shape.point(radius:radius,anomaly:anomaly)
                let delta = point-origin
                light = -delta/max(simd_length(delta),0.000001)
                if active && path.eccentricity != nil { simulatedSeparation = path.distance(anomaly:anomaly) }
                if reveal.planets > 0.1 && mix < 0.5 { marks.append((i,point)) }
            } else if !active { continue }
            let seed = p.name.utf8.reduce(UInt32(23)){ ($0 &* 131) &+ UInt32($1) }
            let large = (p.radius ?? 0) >= 3
            let hues: [SIMD3<Float>] = [[0.46,0.70,0.78],[0.84,0.51,0.32],[0.70,0.59,0.49],
                                        [0.46,0.61,0.85],[0.76,0.55,0.38],[0.52,0.72,0.68]]
            let tint = hues[Int(seed)%hues.count]
            let f = active ? mix : 0
            let pos = point*(1-f)+(center+camera.planet.offset)*f
            let base = p.radius.map { min(14,5+3*sqrt(Float($0))) } ?? 8
            let radius = base*min(1,zoom)*(1-f)+portraitRadius*camera.planet.scale*f
            let alpha = active ? reveal.planets * (p.orbital ? 1 : f) : opacity
            light += (SIMD2<Float>(-0.78,-0.46)-light)*f
            let body = Body(disc:[pos.x,pos.y,radius,alpha],
                            params:[large ? 1:0,Float(seed%10000)*0.019,rotation.x+clock*0.055,rotation.y],
                            light:[light.x,light.y,active ? 1:0,f],
                            color:SIMD4<Float>(tint,0))
            if active { bodies.append(body) } else { bodies.insert(body,at:0) }
        }
    }

    func draw(_ encoder: MTLRenderCommandEncoder, size: SIMD2<Float>, factor: Float) -> Int {
        var info = SIMD4<Float>(size.x/factor,size.y/factor,factor,0)
        func layer(_ list: [Body]) -> Int {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&info,length:16,index:0)
            encoder.setFragmentTexture(sun.noise,index:0)
            var calls = 0
            for var b in list where b.disc.w > 0.001 {
                encoder.setVertexBytes(&b,length:MemoryLayout<Body>.stride,index:1)
                encoder.setFragmentBytes(&b,length:MemoryLayout<Body>.stride,index:0)
                encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
                calls += 1
            }
            return calls
        }
        let back = layer(tracks)
        let middle = sun.draw(encoder,size:size,at:placement)
        return back+middle+layer(bodies)
    }

    static let shader = """

    struct OrbItem { float4 disc, params, light, color; };
    struct OrbOut { float4 position [[position]]; float2 point; };
    vertex OrbOut orbitVertex(uint i [[vertex_id]],constant float4& info [[buffer(0)]],
                               constant OrbItem& b [[buffer(1)]]) {
        float2 offset = (float2(i&1,i>>1)*2-1)*(b.disc.z*1.12f+9);
        float2 pt = (b.disc.xy+offset)/info.xy;
        OrbOut out;
        out.position = float4(pt.x*2-1,1-pt.y*2,0.5f,1);
        out.point = offset;
        return out;
    }
    fragment float4 orbitFragment(OrbOut in [[stage_in]],constant OrbItem& b [[buffer(0)]],
                                  texture3d<float> volume [[texture(0)]]) {
        float2 p=in.point;
        if (b.params.x < 0) {
            float2 cs=b.params.zw;
            // The ring and planet share an affine transform, including the focal offset.
            float2 uv = b.params.x < -1.5f
                ? float2(dot(p,cs),dot(p,float2(-cs.y,cs.x))/b.params.y)
                : float2(dot(p,b.color.xy),dot(p,b.color.zw));
            float radius=length(uv);
            float a;
            float3 tone;
            if (b.params.x < -1.5f) {
                float edge=min(radius-b.light.x,b.disc.z-radius);
                a=0.135f*smoothstep(-1.0f,1.0f,edge)+0.17f*exp(-abs(edge)*1.3f);
                tone=float3(0.19f,1,0.63f);
            } else {
                float selected=b.light.y;
                float d=abs(radius-b.disc.z)/max(length(float2(dfdx(radius),dfdy(radius)))*0.5f,0.5f);
                float aa=0.46f;
                a=(1.0f-smoothstep(0.16f,0.5f+aa,d))*(0.35f+0.46f*selected);
                a+=selected*0.13f*exp(-d*0.24f);
                if (b.light.z>0.5f) {
                    // Unknown eccentricity is indicated by a dashed circular guide.
                    float segments=clamp(round(b.disc.z*0.48f),8.0f,100.0f);
                    a*=smoothstep(-0.2f,0.2f,cos(atan2(uv.y,uv.x)*segments));
                }
                tone=mix(float3(0.62f,0.74f,0.92f),float3(0.29f,0.89f,1),selected);
            }
            return float4(tone,1)*(a*b.disc.w);
        }
        float2 q=p/b.disc.z;
        float r=length(q);
        float aa=max(fwidth(r),0.001f);
        float outside=max(0.0f,r-1);
        float3 tint=b.color.rgb;
        float halo=0.31f*exp(-outside*23.0f);
        float ring=b.light.z*(1-b.light.w)*(1-smoothstep(0.32f,1.1f,abs(length(p)-b.disc.z-5)));
        float3 glow=tint*halo+float3(0.35f,0.93f,1.0f)*ring;
        if (r>1+aa) return float4(glow,ring)*b.disc.w;
        float3 n=float3(q,sqrt(max(0.0f,1-dot(q,q))));
        float3 light=normalize(float3(b.light.xy,0.39f));
        float incident=dot(n,light);
        float3 v=n;
        v.yz=spin2(v.yz,b.params.w-0.21f);
        v.xz=spin2(v.xz,b.params.z);
        v+=b.params.y;
        float3 a=stellarNoise(volume,v*3);
        float3 m=stellarNoise(volume,v*8+a*1.8f);
        float3 h=stellarNoise(volume,v*23+m+a);
        float rough=0.54f*a.x+0.28f*m.y+0.16f*h.z;
        float3 fine=stellarNoise(volume,v*67+3*h);
        float grain=stellarNoise(volume,v*181+fine*4).x;
        rough+=0.09f*fine.z+0.038f*grain;
        float3 stone=mix(tint*float3(0.22f,0.29f,0.37f),tint*1.1f,smoothstep(-0.14f,0.11f,rough));
        stone+=0.23f*h.x+0.14f*fine.y+0.07f*grain;
        float bands=0.5f+0.26f*sin(35*v.y+4*m.x)+0.13f*sin(104*v.y+6*a.x+2*h.y);
        float3 surface=b.params.x>0.5f ? mix(tint*0.46f,float3(1,0.89f,0.77f),bands):stone;
        float veil=smoothstep(0.11f,0.33f,a.z+m.x*0.49f+h.y*0.29f+fine.x*0.16f);
        surface=mix(surface,float3(0.93f,0.96f,1.0f),veil*0.84f);
        float limb=pow(1-n.z,3.8f);
        float3 rgb=surface*(0.055f+1.24f*pow(saturate(incident+0.025f),0.72f));
        rgb+=float3(0.49f,0.77f,1)*limb*(0.19f+0.91f*saturate(incident+0.3f));
        float mask=1-smoothstep(1-aa,1+aa,r);
        return float4(rgb*mask+glow*(1-mask),mask)*b.disc.w;
    }
    """
}
