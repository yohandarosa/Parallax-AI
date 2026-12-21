import Foundation
import Metal
import simd

/// Local camera in units of one Hubble frame width. Depth is illustrative only.
final class Nebula {
    private let gas, points: MTLRenderPipelineState
    private let fields: [MTLBuffer]
    private let indices: MTLBuffer
    private let indexCount: Int
    struct Marker {
        let index: Int
        let image: MTLTexture
        let center: SIMD2<Float>
    }
    var markers = [Marker]()
    var origin: SIMD2<Float>?
    var progress: Float {
        let t = min(1,elapsed/2.5)
        return t*t*(3-2*t)
    }
    var image: MTLTexture?
    var field: Int?
    var fieldCount: Int { field.map { fields[$0].length/32 } ?? 0 }
    var zoom: Float = 1
    var offset = SIMD2<Float>.zero
    var departure: Float = 0
    var elapsed: Float = 0
    var time: Float = 0
    var centerY: Float = 0.41

    init(device: MTLDevice,library: MTLLibrary) throws {
        func pipeline(_ vertex: String,_ fragment: String, additive: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name:vertex)
            d.fragmentFunction = library.makeFunction(name:fragment)
            let a = d.colorAttachments[0]!
            a.pixelFormat = .bgra8Unorm
            a.isBlendingEnabled = true
            a.sourceRGBBlendFactor = .one
            a.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .zero
            a.destinationAlphaBlendFactor = .one
            return try device.makeRenderPipelineState(descriptor:d)
        }
        gas = try pipeline("gasVertex","gasFragment",additive:false)
        points = try pipeline("fieldVertex","starLight",additive:true)
        fields = try Plate.all.indices.map { k in
            guard let url = Bundle.main.url(forResource:"Field\(k)",withExtension:"bin") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let data = try Data(contentsOf:url)
            guard data.count == [2265,11630,21652,6806][k]*32,
                  let b = data.withUnsafeBytes({device.makeBuffer(bytes:$0.baseAddress!,length:$0.count)})
            else { throw CocoaError(.fileReadCorruptFile) }
            return b
        }
        var grid = [UInt16]()
        for y in 0..<128 {
            for x in 0..<128 {
                let v = UInt16(y*129+x)
                grid.append(contentsOf:[v,v+1,v+129,v+129,v+1,v+130])
            }
        }
        indexCount = grid.count
        guard let buffer = device.makeBuffer(bytes:grid,length:grid.count*2) else { throw CocoaError(.fileReadTooLarge) }
        indices = buffer
    }

    private func cloud(_ encoder: MTLRenderCommandEncoder, image: MTLTexture, center: SIMD2<Float>,
                       aspect: Float, width: Float, eye: SIMD4<Float>) {
        var info = SIMD4<Float>(aspect,Float(image.height)/Float(image.width),width,center.y)
        var camera = eye
        camera.z = center.x
        encoder.setVertexBytes(&info,length:16,index:0)
        encoder.setVertexBytes(&camera,length:16,index:1)
        encoder.setRenderPipelineState(gas)
        encoder.setVertexTexture(image,index:0)
        encoder.setFragmentTexture(image,index:0)
        encoder.drawIndexedPrimitives(type:.triangle,indexCount:indexCount,indexType:.uint16,
                                      indexBuffer:indices,indexBufferOffset:0,instanceCount:3)
    }

    func draw(_ encoder: MTLRenderCommandEncoder, size: SIMD2<Float>, scale: Float) -> Int {
        let aspect = size.x/size.y
        guard let field else {
            for m in markers {
                cloud(encoder,image:m.image,center:m.center,aspect:aspect,width:0.23,eye:[0,0,0,0.94])
            }
            return markers.count
        }
        guard let image else { return 0 }
        let smooth = progress
        let fade = 1-departure*departure*(3-2*departure)
        let extent = zoom * (0.23 + smooth*1.03)*(0.58+0.42*fade)
        let arc = SIMD2<Float>(sin(time*0.59)*0.20,cos(time*0.61)*0.105) * smooth + offset
        let end = SIMD2<Float>(0.5,centerY)
        let center = end + ((origin ?? end)-end)*(1-smooth)
        var info = SIMD4<Float>(aspect,center.x,extent,center.y)
        var eye = SIMD4<Float>(arc.x,arc.y,scale,fade*(origin == nil ? 0.12+0.88*smooth : smooth))
        encoder.setVertexBytes(&info,length:16,index:0)
        encoder.setVertexBytes(&eye,length:16,index:1)
        encoder.setRenderPipelineState(points)
        encoder.setVertexBuffer(fields[field],offset:0,index:2)
        encoder.drawPrimitives(type:.point,vertexStart:0,vertexCount:fields[field].length/32)
        if origin != nil { eye.w = fade*(0.94+0.06*smooth) }
        cloud(encoder,image:image,center:center,aspect:aspect,width:extent,eye:eye)
        return 2
    }

    static let shader = """

    struct DustVertex {
        float4 clip [[position]];
        float2 uv;
        float layer;
        float fade;
    };

    // Perspective projection from a shallow arc, looking at the centre of the field.
    float4 cameraProject(float3 xyz,float4 view,float4 eye) {
        float3 cam = float3(eye.xy,1.0f);
        float3 forward = normalize(-cam);
        float3 right = normalize(cross(float3(0,1,0),-forward));
        float3 down = cross(-forward,right);
        float3 v = xyz-cam;
        float z = dot(v,forward);
        return float4((2*eye.z-1)*z+dot(v,right)*2*view.z,
                      (1-2*view.w)*z-dot(v,down)*2*view.z*view.x,0.5f*z,z);
    }

    vertex DustVertex gasVertex(uint i [[vertex_id]],uint layer [[instance_id]],
                                constant float4 &view [[buffer(0)]],constant float4 &eye [[buffer(1)]],
                                texture2d<float> plate [[texture(0)]]) {
        constexpr sampler mip(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
        float2 uv=float2(i%129,i/129)/128.0f;
        float3 blurred=plate.sample(mip,uv,level(5.5f)).rgb;
        float depth = smoothstep(0.06f,0.86f,dot(blurred,float3(0.30f,0.56f,0.14f)));
        float relief = (float(layer)-1.0f)*(0.04f+0.17f*depth);
        float2 plane = (uv-0.5f)*float2(1,view.y);
        DustVertex o;
        // Preserve registration on axis. Off-axis depth is a visual effect, not astrometry.
        o.clip = cameraProject(float3(plane*(1-relief),relief),view,eye);
        o.uv=uv;
        o.layer=float(layer);
        o.fade=eye.w;
        return o;
    }

    fragment float4 gasFragment(DustVertex v [[stage_in]],texture2d<float> plate [[texture(0)]]) {
        constexpr sampler mip(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        float2 p = abs(v.uv*2-1);
        float edge = (1-smoothstep(0.60f,1.0f,max(p.x,p.y)))*(1-smoothstep(0.64f,1.19f,length(p)));
        float3 color=plate.sample(mip,v.uv).rgb;
        float3 cloud=plate.sample(mip,v.uv,level(4.0f)).rgb;
        float lum=dot(cloud,float3(0.30f,0.56f,0.14f));
        float mask = smoothstep(0.018f,0.35f,lum);
        float alpha;
        if (v.layer < 0.5f) { color = cloud*0.76f; alpha=0.56f*mask; }
        else if (v.layer < 1.5f) { color=cloud; alpha=0.58f*mask; }
        else { alpha=0.25f+0.75f*smoothstep(0.025f,0.32f,max(lum,max(color.r,color.b))); }
        alpha *= edge*v.fade;
        return float4(color*alpha,alpha);
    }

    struct SkyDirection { float4 projected; uint4 identity; };
    vertex Point fieldVertex(uint i [[vertex_id]],constant float4 &view [[buffer(0)]],
                             constant float4 &eye [[buffer(1)]],device const SkyDirection *stars [[buffer(2)]]) {
        float4 star=stars[i].projected;
        Point p;
        // A direction-only background. No distance or physical association is assigned.
        float2 xy=star.xy+eye.xy*0.30f;
        p.clip=float4(2*view.y-1+2*xy.x*view.z,1-2*view.w-2*xy.y*view.z*view.x,0.5f,1);
        float b=saturate((21-star.z)/12.0f);
        p.diameter=eye.z*(4.2f+11*b*b);
        p.energy=(0.6f+1.3f*b)*sqrt(eye.w);
        p.tint=isfinite(star.w) ? mix(float3(0.55,0.79,1),float3(1,0.65,0.42),smoothstep(0.3f,3.8f,star.w)) : float3(1);
        return p;
    }
    """
}
