import Metal
import simd

/// Analytic visible hemisphere. The stellar globe is a local, non-metric inset.
final class Photosphere {
    private let pipeline: MTLRenderPipelineState
    let noise: MTLTexture
    var profile: StellarProfile?
    var amount: Float = 0
    var time: Float = 0
    var zoom: Float = 1
    var angles = SIMD2<Float>.zero
    var centerY: Float = 0.41
    var radius: Float = 0.34

    init(device: MTLDevice, library: MTLLibrary) throws {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba8Unorm
        d.width = 64
        d.height = 64
        d.depth = 64
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor:d) else { throw CocoaError(.fileReadTooLarge) }
        var values = [UInt32](repeating:0,count:64*64*64)
        var state: UInt32 = 0x89b3ac21
        for i in values.indices {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            values[i] = state
        }
        values.withUnsafeBytes {
            texture.replace(region:MTLRegionMake3D(0,0,0,64,64,64),mipmapLevel:0,slice:0,
                            withBytes:$0.baseAddress!,bytesPerRow:256,bytesPerImage:16384)
        }
        noise = texture
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name:"globeVertex")
        desc.fragmentFunction = library.makeFunction(name:"globeFragment")
        let a = desc.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.sourceAlphaBlendFactor = .zero
        a.destinationAlphaBlendFactor = .one
        pipeline = try device.makeRenderPipelineState(descriptor:desc)
    }

    var disc: StarDisc {
        StarDisc(center:[0.5,0.45+(centerY-0.45)*amount],
                 radius:radius*zoom*(0.03+0.97*amount),amount:amount)
    }

    func draw(_ encoder: MTLRenderCommandEncoder, size: SIMD2<Float>, at placement: StarDisc? = nil) -> Int {
        let pose = placement ?? disc
        guard pose.amount > 0, let p = profile else { return 0 }
        let r = pose.radius
        var rect = SIMD4<Float>(size.x/size.y,pose.center.y,r,pose.center.x)
        var color = SIMD4<Float>(p.tint,p.compact ? 1 : 0)
        var params = SIMD4<Float>(angles.x,angles.y,time,r*size.x)
        var seed = SIMD4<Float>(p.seed,pose.amount)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&rect,length:16,index:0)
        encoder.setFragmentBytes(&color,length:16,index:0)
        encoder.setFragmentBytes(&params,length:16,index:1)
        encoder.setFragmentBytes(&seed,length:16,index:2)
        encoder.setFragmentTexture(noise,index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        return 1
    }

    static let shader = """

    struct GlobeOut { float4 position [[position]]; float2 point; };

    vertex GlobeOut globeVertex(uint id [[vertex_id]],constant float4& rect [[buffer(0)]]) {
        float2 p = (float2(id & 1, id >> 1)*2-1)*2.65f;
        GlobeOut out;
        out.point = p;
        out.position = float4(2*rect.w-1+p.x*rect.z*2,(1-2*rect.y)+p.y*rect.z*rect.x*2,0.5f,1);
        return out;
    }

    float3 stellarNoise(texture3d<float> tex,float3 p) {
        constexpr sampler s(coord::normalized, address::repeat, filter::linear);
        return tex.sample(s,p*(1.0f/64),level(0)).rgb-0.5f;
    }

    float2 spin2(float2 p, float angle) {
        float cs=cos(angle), sn=sin(angle);
        return float2(cs*p.x-sn*p.y,sn*p.x+cs*p.y);
    }

    // Arch filaments near the limb. Each filament is defined in a local tangent frame.
    float archLight(float2 p,float angle,float span,float seed,float t,texture3d<float> tex) {
        float2 v=spin2(p,-angle);
        v.x-=0.975f;
        if (abs(v.y)>span*1.6f || v.x>span*1.7f) return 0;
        float3 w=stellarNoise(tex,float3(v*32,seed+t*0.25f));
        float fuzz=stellarNoise(tex,float3(v*99,seed+t*0.43f)).r;
        float2 local=float2(v.x*1.12f,v.y+0.26f*v.x);
        float d=length(local)/span + 0.165f*w.x+0.082f*fuzz;
        d+=0.08f*sin(8*local.y/span+seed+0.35f*t);
        float strands=exp(-abs(d-0.94f)*54)+0.6f*exp(-abs(d-0.82f)*60)+0.5f*exp(-abs(d-1.10f)*41);
        float flicker=0.67f+0.21f*sin(seed+t*0.55f);
        return (strands+0.26f*exp(-abs(d-0.93f)*7))*(0.64f+0.95f*w.g+fuzz*0.66f)*flicker;
    }

    fragment float4 globeFragment(GlobeOut in [[stage_in]],constant float4& hue [[buffer(0)]],
                                  constant float4& motion [[buffer(1)]],constant float4& seed [[buffer(2)]],
                                  texture3d<float> volume [[texture(0)]]) {
        float2 q=in.point;
        float r=length(q);
        if (r>2.65f) discard_fragment();
        float t=motion.z;
        float3 tint=hue.rgb;
        float active=1.0f-hue.w*0.93f;
        float aa=1.35f/max(1.0f,motion.w);
        float3 radiance=float3(0);
        float coverage=1-smoothstep(1-aa,1+aa,r);
        float3 rimColor=mix(tint*tint,tint,0.46f);
        if (r>1-aa) {
            float h=max(0.0f,r-1);
            float3 skyGlow=tint*(0.046f*exp(-h*2.15f)+0.21f*exp(-h*6));
            if (h<0.82f) {
                float2 direction=q/max(r,0.001f);
                float3 dir=float3(spin2(direction,0.035f*motion.x),h*0.22f);
                float3 wind=stellarNoise(volume,seed.xyz+dir*6-float3(0,0,t*0.065f));
                dir.xy+=wind.xy*h*0.15f;
                float3 waves=stellarNoise(volume,dir*22+seed.xyz-float3(0,0,t*0.19f));
                float strand=stellarNoise(volume,dir*104+waves*0.6f+seed.xyz-float3(0,0,t*0.52f)).x;
                float streamer=clamp(0.54f+wind.x+waves.y*0.8f+strand*0.54f,0.05f,1.3f);
                skyGlow+=rimColor*(0.53f*exp(-h*19)+active*0.57f*streamer*exp(-h*8));
                float flame=exp(-h*(48-26*streamer))*(0.75f+0.9f*strand+waves.z);
                skyGlow+=tint*flame;
                float a=seed.x+0.08f*sin(0.23f*t)+motion.y*0.1f+motion.x*0.24f;
                float arcs=archLight(q,a,0.16f+0.045f*sin(seed.z),seed.y,t,volume)
                           +archLight(q,a+2.3f+0.61f*sin(seed.y),0.091f,seed.z,t,volume)
                           +archLight(q,a+4.0f+0.55f*cos(seed.z),0.165f+0.055f*sin(seed.y),seed.x,t,volume);
                skyGlow+=active*(tint+0.28f)*arcs;
            }
            radiance=skyGlow*(1-coverage)*smoothstep(0.0f,0.55f,2.65f-r);
        }
        if (coverage>0) {
            // Rotate the reconstructed sphere in 3D before sampling, without UV seams.
            float mu=sqrt(max(0.0f,1-dot(q,q)));
            float3 p=float3(q,mu);
            p.yz=spin2(p.yz,motion.y);
            p.xz=spin2(p.xz,motion.x-0.056f*t);
            float3 offset=seed.xyz+float3(0.0f,0.0f,0.032f*t);
            float3 c=stellarNoise(volume,p*3.1f+offset);
            float3 m=stellarNoise(volume,p*7.7f+offset*1.5f+c*1.15f);
            float3 flow=p+0.078f*c+0.031f*m;
            float3 curl=stellarNoise(volume,flow*17+offset*2.1f);
            float3 w=flow+0.012f*curl;
            float3 v=stellarNoise(volume,w*34+offset*3.1f);
            float3 grain=stellarNoise(volume,w*84+v*0.69f+offset*5.7f);
            float3 dust=stellarNoise(volume,w*196+grain*0.41f+offset*8);
            float fine=smoothstep(36.0f,215.0f,motion.w);
            float cells=1.0f-smoothstep(0.0f,0.16f,abs(grain.r+0.22f*dust.b));
            float heat=0.585f+0.30f*c.x+0.29f*m.y+0.28f*curl.z+0.24f*v.x;
            heat+=fine*(0.27f*grain.y+0.30f*dust.r-0.16f*cells);
            float magnetic=m.z+0.67f*c.y+0.32f*curl.x+0.16f*v.y;
            float spots=smoothstep(0.48f,0.70f,magnetic);
            float faculae=exp(-abs(magnetic-0.405f)*23)*max(0.0f,v.b+0.48f);
            heat=mix(0.67f,heat+0.32f*faculae-0.71f*spots,active);
            heat=clamp(heat,0.02f,1.14f);
            float3 deep=tint*tint*float3(0.41f);
            float3 light=mix(deep,tint,smoothstep(0.02f,0.64f,heat));
            light=mix(light,mix(tint,float3(1),0.92f),smoothstep(0.55f,1.13f,heat));
            float3 ember=mix(tint,float3(1,0.84f,0.43f),0.77f);
            float3 warm=mix(tint*tint*0.32f,ember,smoothstep(0.08f,0.97f,heat));
            warm+=float3(0.19f,0.29f,0.31f)*smoothstep(0.7f,1.15f,heat);
            light=mix(light,warm,saturate((0.66f-tint.g)*3.2f));
            light*=0.43f+0.68f*pow(mu,0.7f);
            light*=1-0.67f*spots*spots*active;
            light+=tint*0.22f*exp(-abs(1-r)*100);
            radiance+=coverage*light;
        }
        float opacity=smoothstep(0.0f,0.24f,seed.w);
        return float4(radiance*opacity,coverage*opacity);
    }
    """
}
