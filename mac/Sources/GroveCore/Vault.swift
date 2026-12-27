@preconcurrency import CryptoKit
import Foundation

public extension Data {
    var base64url: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(base64url s: String) {
        guard s.utf8.allSatisfy({ $0 == 45 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }), s.utf8.count % 4 != 1 else { return nil }
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.utf8.count % 4 != 0 { t += "=" }
        self.init(base64Encoded: t)
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Everything derived from the secret the two devices share.
public struct Vault: Sendable {
    public struct Refused: Error {}
    public let secret: Data
    /// Names this pairing on the network. Knowing it opens nothing.
    public let space: String
    private let key: SymmetricKey

    public init(secret: Data) {
        self.secret = secret
        func derive(_ info: String, _ n: Int) -> Data {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(), info: Data(info.utf8), outputByteCount: n).withUnsafeBytes { Data($0) }
        }
        space = derive("grove/space", 16).hex
        key = SymmetricKey(data: derive("grove/enc", 32))
    }

    public static func newSecret() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
    public var bonjourID: String { String(space.prefix(16)) }
    public static let request = "req"
    public static func reply(to rid: String) -> String { "res:" + rid }

    public func seal(_ plain: Data, _ label: String, nonce: Data? = nil) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: nonce.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce(), authenticating: Data(label.utf8))
        return Data(box.combined!.base64url.utf8)
    }

    public func open(_ body: Data, _ label: String) throws -> Data {
        guard let raw = Data(base64url: String(decoding: body, as: UTF8.self)), raw.count >= 28 else { throw Refused() }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: key, authenticating: Data(label.utf8))
    }

    /// What the phone scans. Addresses and port are only hints; the phone also finds this Mac by itself.
    public func pairLink(hosts: [String], port: Int, name: String) -> String {
        var ok = CharacterSet(charactersIn: "a"..."z")
        ok.insert(charactersIn: "A"..."Z")
        ok.insert(charactersIn: "0"..."9")
        ok.insert(charactersIn: "-._~")
        return "grove://pair?v=2&s=\(secret.base64url)&h=\(hosts.joined(separator: ","))&p=\(port)&n=" + (name.addingPercentEncoding(withAllowedCharacters: ok) ?? "Mac")
    }
}
