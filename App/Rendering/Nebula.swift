import Foundation
import Metal
import simd

/// Local camera in units of one Hubble frame width. Depth is illustrative only.
final class Nebula {
    private let gas: MTLRenderPipelineState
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
    // Fade the map early so the photograph keeps its own stars and black levels.
    var mapOpacity: Float {
        guard field != nil else { return 1 }
        guard origin != nil else { return 0 }
        return 1 - SystemTransition(progress: elapsed / 0.55).pullback
    }
    var zoom: Float = 1
    var offset = SIMD2<Float>.zero
    var departure: Float = 0
    var elapsed: Float = 0
    var time: Float = 0
    var centerY: Float = 0.41

    init(device: MTLDevice,library: MTLLibrary) throws {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name:"gasVertex")
        d.fragmentFunction = library.makeFunction(name:"gasFragment")
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.sourceAlphaBlendFactor = .zero
        a.destinationAlphaBlendFactor = .one
        gas = try device.makeRenderPipelineState(descriptor:d)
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

    func draw(_ encoder: MTLRenderCommandEncoder, size: SIMD2<Float>) -> Int {
        let aspect = size.x/size.y
        guard field != nil else {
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
        let opacity = origin == nil ? 0.12 + 0.88*smooth : 0.94 + 0.06*smooth
        cloud(encoder,image:image,center:center,aspect:aspect,width:extent,eye:[arc.x,arc.y,0,fade*opacity])
        return 1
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
    """
}
