import SwiftUI
import Metal

// This file is compiled only in GaiaCompare. Both paths use the same SwiftUI timeline.
struct MetalSky: UIViewRepresentable {
    let field: Field
    let frame: Frame
    let tick: Double
    let recorder: Recorder

    func makeUIView(context: Context) -> Surface { Surface(field: field) }
    func updateUIView(_ view: Surface, context: Context) {
        let start = CACurrentMediaTime()
        if view.submit(frame) { recorder.record(tick: tick, began: start) }
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        private let queue: MTLCommandQueue
        private let pipeline: MTLRenderPipelineState
        private let dots: MTLBuffer
        private let styles: MTLBuffer
        private let count: Int

        init(field: Field) {
            let device = MTLCreateSystemDefaultDevice()!
            queue = device.makeCommandQueue()!
            let library = try! device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "project")
            descriptor.fragmentFunction = library.makeFunction(name: "disc")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try! device.makeRenderPipelineState(descriptor: descriptor)
            count = field.dots.count
            precondition(MemoryLayout<Field.Dot>.stride == 32 && MemoryLayout<Frame>.stride == 80)
            dots = field.dots.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count)! }
            styles = Field.styles.map(\.rgba).withUnsafeBytes {
                device.makeBuffer(bytes: $0.baseAddress!, length: $0.count)!
            }
            super.init(frame: .zero)
            let surface = layer as! CAMetalLayer
            surface.device = device
            surface.pixelFormat = .bgra8Unorm
            surface.framebufferOnly = true
            isOpaque = true
        }

        required init?(coder: NSCoder) { nil }

        func submit(_ frame: Frame) -> Bool {
            let surface = layer as! CAMetalLayer
            let pixels = CGSize(width: CGFloat(frame.screen.x * frame.screen.w),
                                height: CGFloat(frame.screen.y * frame.screen.w))
            if surface.drawableSize != pixels { surface.drawableSize = pixels }
            guard let drawable = surface.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return false }
            let pass = MTLRenderPassDescriptor()
            let color = pass.colorAttachments[0]!
            color.texture = drawable.texture
            color.loadAction = .clear
            color.storeAction = .store
            color.clearColor = MTLClearColorMake(0, 0, 0, 1)
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
            var uniforms = frame
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(dots, offset: 0, index: 0)
            encoder.setVertexBuffer(styles, offset: 0, index: 1)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Frame>.stride, index: 2)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
            return true
        }

        // Match Frame.project, including the 45% vertical center and near plane.
        private static let shader = """
        #include <metal_stdlib>
        using namespace metal;
        struct Dot { float3 position; uint style; };
        struct Frame { float4 eye, right, up, forward, screen; };
        struct Point { float4 clip [[position]]; float size [[point_size]]; float4 tint; };
        vertex Point project(uint i [[vertex_id]], device const Dot *dots [[buffer(0)]],
                             constant float4 *palette [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
            float3 v = dots[i].position - f.eye.xyz;
            float z = dot(v, f.forward.xyz);
            float4 style = palette[dots[i].style];
            Point p;
            p.clip = float4(2*dot(v,f.right.xyz)*f.screen.z/f.screen.x,
                            2*dot(v,f.up.xyz)*f.screen.z/f.screen.y + 0.1*z, 0.5*z, z);
            if (z <= 0.001) p.clip = float4(2,2,2,1);
            p.size = style.w * f.screen.w;
            p.tint = float4(style.rgb, p.size);
            return p;
        }
        fragment float4 disc(Point p [[stage_in]], float2 uv [[point_coord]]) {
            float a = saturate(0.5 + (0.5 - distance(uv,float2(0.5))) * p.tint.w);
            return float4(p.tint.rgb, a);
        }
        """
    }
}
