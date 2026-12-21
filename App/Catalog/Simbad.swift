import Foundation
import CryptoKit

/// Snapshot of CDS/SIMBAD. NAME is an alias, not necessarily an IAU proper name.
struct SimbadObject {
    let alias, identifier, code, description, spectrum, reference: String
    var title: String {
        if !alias.isEmpty { return alias }
        // SIMBAD uses a leading "* " as a catalog prefix. Keep the full ID in details.
        return identifier.hasPrefix("* ") ? String(identifier.dropFirst(2)) : identifier
    }
    var classification: String { description }

}

/// Sorted 64-bit Gaia keys. Only the record being inspected is decoded to strings.
struct SimbadIndex {
    private let data: Data
    let count: Int

    init(_ url: URL) throws {
        let bytes = try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count >= 8, bytes.prefix(4) == Data("SIM1".utf8),
              SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined() ==
              "fa17be7c47d73d52deb2c4321cb19de3238c8bbc1fb8a85bfde66ccdbcfced98" else { throw CocoaError(.fileReadCorruptFile) }
        count = bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset:4,as:UInt32.self)) }
        guard 8+16*count <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    subscript(id: UInt64) -> SimbadObject? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> SimbadObject? in
            var low = 0, high = count
            while low < high {
                let mid = (low+high)/2
                let base = 8+16*mid
                let key = bytes.loadUnaligned(fromByteOffset:base,as:UInt64.self)
                if key < id { low = mid+1; continue }
                if key > id { high = mid; continue }
                let body = 8+16*count
                let start = body+Int(bytes.loadUnaligned(fromByteOffset:base+8,as:UInt32.self))
                let end = body+Int(bytes.loadUnaligned(fromByteOffset:base+12,as:UInt32.self))
                guard start < end, end <= bytes.count else { return nil }
                let values = String(decoding:bytes[start..<end],as:UTF8.self)
                    .split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
                guard values.count == 6 else { return nil }
                return SimbadObject(alias:values[0],identifier:values[1],code:values[2],
                                    description:values[3],spectrum:values[4],reference:values[5])
            }
            return nil
        }
    }
}
