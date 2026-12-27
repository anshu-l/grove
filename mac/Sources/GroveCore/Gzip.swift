import Foundation

/// Plain .gz files, so a backup opens in Finder without Grove.
enum Gzip {
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    private static func crc(_ d: Data) -> UInt32 { ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) } }
    private static func le(_ n: UInt32) -> Data { Data((0..<4).map { UInt8(n >> ($0 * 8) & 255) }) }

    static func pack(_ d: Data) throws -> Data {
        let body = try (d as NSData).compressed(using: .zlib) as Data // bare deflate, which is what gzip wraps
        return Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 19]) + body + le(crc(d)) + le(UInt32(truncatingIfNeeded: d.count))
    }

    /// Anything that is not a .gz comes back as it is.
    static func unpack(_ d: Data) throws -> Data {
        guard d.starts(with: [0x1F, 0x8B]) else { return d }
        let b = [UInt8](d.prefix(10)), broken = CocoaError(.fileReadCorruptFile)
        guard d.count > 18, b[2] == 8, b[3] & 0b1111_0111 == 0 else { throw broken }
        var body = d.dropFirst(10)
        if b[3] & 8 != 0 { guard let end = body.firstIndex(of: 0) else { throw broken }; body = body[(end + 1)...] } // a file name
        let out = try (body.dropLast(8) as Data as NSData).decompressed(using: .zlib) as Data
        guard le(crc(out)) == Data(body.suffix(8).prefix(4)) else { throw broken }
        return out
    }
}
