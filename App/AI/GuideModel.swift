import Foundation
import Accelerate
import CryptoKit

/// Local FunctionGemma 270M reranker. The input is a batch of independent, fixed-length
/// actions, not free text. Scores are Yes minus No logits at the eighth token.
final class GuideModel {
    static let digest = "4ef2d7629617fa52976cd3a3cc107ef6bf9098e08db8e82511afa47c0ad031dd"
    private let data: Data
    private let tokenRows: [Int:Int]
    private static let n = 8, d = 640

    init(_ url: URL) throws {
        let bytes = try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count == 101066848, bytes.prefix(4)==Data("PG08".utf8),
              SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==Self.digest
        else { throw CocoaError(.fileReadCorruptFile) }
        var rows = [Int:Int]()
        bytes.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            let count = Int(b.loadUnaligned(fromByteOffset:4,as:UInt32.self))
            for i in 0..<count { rows[Int(b.loadUnaligned(fromByteOffset:8+i*4,as:UInt32.self))] = i }
        }
        tokenRows = rows
        data = bytes
    }

    private struct Reader {
        var address: UnsafeRawPointer
        mutating func floats(_ count: Int) -> UnsafePointer<Float> {
            defer { address += 4*count }
            return address.assumingMemoryBound(to:Float.self)
        }
    }

    /// The caller serializes inferences. Use a single 5 MiB tile for unpacking
    /// int8 weights and apply the per-output scales after the product.
    func scores(_ context: [[Int]]) throws -> [Float] {
        let n = Self.n, d = Self.d
        guard (1...16).contains(context.count),context.allSatisfy({ $0.count==n }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // The export keeps only the action vocabulary. Reject unknown tokens before reading weights.
        let indices = context.flatMap { $0 }.compactMap { tokenRows[$0] }
        let m = context.count*n
        guard indices.count==m else { throw CocoaError(.fileReadCorruptFile) }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var reader = Reader(address:bytes.baseAddress!+8+tokenRows.count*4)
            let table = reader.floats(tokenRows.count*d)
            let head = reader.floats(d), final = reader.floats(d)
            let rotary = reader.floats(n*128*4)
            var h = [Float](repeating:0,count:m*d)
            for i in indices.indices {
                for j in 0..<d { h[i*d+j] = table[indices[i]*d+j] }
            }
            let tile = UnsafeMutablePointer<Float>.allocate(capacity:2048*d)
            defer { tile.deallocate() }
            func linear(_ x:[Float], _ width:Int) -> [Float] {
                let k = x.count/m
                let scales = reader.floats(width)
                let w = reader.address.assumingMemoryBound(to:Int8.self)
                reader.address += k*width
                vDSP_vflt8(w,1,tile,1,vDSP_Length(k*width))
                var y = [Float](repeating:0,count:m*width)
                cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,Int32(m),Int32(width),Int32(k),
                            1,x,Int32(k),tile,Int32(k),0,&y,Int32(width))
                y.withUnsafeMutableBufferPointer { out in
                    for i in 0..<m {
                        let p = out.baseAddress!+i*width
                        vDSP_vmul(p,1,scales,1,p,1,vDSP_Length(width))
                    }
                }
                return y
            }
            func norm(_ x:[Float],_ w:UnsafePointer<Float>,_ k:Int=640) -> [Float] {
                var out = [Float](repeating:0,count:x.count)
                x.withUnsafeBufferPointer { input in
                    out.withUnsafeMutableBufferPointer { output in
                        for i in stride(from:0,to:x.count,by:k) {
                            let p=input.baseAddress!+i, q=output.baseAddress!+i
                            var sum:Float=0
                            vDSP_svesq(p,1,&sum,vDSP_Length(k))
                            var scale:Float=1/sqrt(sum/Float(k)+0.000001)
                            vDSP_vsmul(p,1,&scale,q,1,vDSP_Length(k))
                            vDSP_vmul(q,1,w,1,q,1,vDSP_Length(k))
                        }
                    }
                }
                return out
            }
            func rotate(_ x:inout [Float],_ heads:Int,_ trig:UnsafePointer<Float>) {
                for i in 0..<m {
                    let cs = trig+(i%n)*128, sn = cs+n*128
                    for j in 0..<heads {
                        let offset = (i*heads+j)*256
                        for k in 0..<128 {
                            let a=x[offset+k], b=x[offset+128+k]
                            x[offset+k]=a*cs[k]-b*sn[k]
                            x[offset+128+k]=b*cs[k]+a*sn[k]
                        }
                    }
                }
            }
            func attention(_ q:[Float],_ k:[Float],_ v:[Float]) -> [Float] {
                var out = [Float](repeating:0,count:m*1024)
                var weights = [Float](repeating:0,count:n)
                for t in 0..<m {
                    let start=t-t%n
                    for j in 0..<4 {
                        let off=(4*t+j)*256
                        var peak = -Float.infinity
                        for p in start...t {
                            var dot:Float=0
                            for a in 0..<256 { dot += q[off+a]*k[p*256+a] }
                            weights[p-start]=dot/16
                            peak=max(peak,dot/16)
                        }
                        var sum:Float=0
                        for p in start...t {
                            weights[p-start]=exp(weights[p-start]-peak)
                            sum += weights[p-start]
                        }
                        for p in start...t {
                            let w=weights[p-start]/sum
                            for a in 0..<256 { out[off+a] += w*v[p*256+a] }
                        }
                    }
                }
                return out
            }
            for layer in 0..<18 {
                try Task.checkCancellation()
                let input=reader.floats(d), qn=reader.floats(256), kn=reader.floats(256)
                let post=reader.floats(d), preMLP=reader.floats(d), postMLP=reader.floats(d)
                let x=norm(h,input)
                var q=norm(linear(x,1024),qn,256)
                var k=norm(linear(x,256),kn,256)
                let v=linear(x,256)
                let trig = rotary+(layer%6 == 5 ? 2*n*128 : 0)
                rotate(&q,4,trig)
                rotate(&k,1,trig)
                let att=norm(linear(attention(q,k,v),d),post)
                for i in h.indices { h[i] += att[i] }
                let z=norm(h,preMLP)
                var gate=linear(z,2048)
                let up=linear(z,2048)
                for i in gate.indices {
                    let a = gate[i]
                    gate[i] = 0.5*a*(1+tanh(0.79788456*a*(1+0.044715*a*a)))*up[i]
                }
                let ff=norm(linear(gate,d),postMLP)
                for i in h.indices { h[i] += ff[i] }
            }
            guard reader.address == bytes.baseAddress!+bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            let output=norm(h,final)
            return context.indices.map { b in
                var score:Float=0
                for i in 0..<d { score += output[((b+1)*n-1)*d+i]*head[i] }
                return score
            }
        }
    }
}

actor LocalGuide {
    static let shared = LocalGuide()
    private var model: GuideModel?
    func scores(_ contexts: [[Int]]) -> [Float]? {
        guard !Task.isCancelled, let url = Bundle.main.url(forResource:"Parallax",withExtension:"g8") else { return nil }
        do {
            if model == nil { model = try GuideModel(url) }
            guard let scores = try model?.scores(contexts),scores.allSatisfy(\.isFinite), !Task.isCancelled else { return nil }
            return scores
        } catch { return nil }
    }
}
