import Foundation
import GroveCore
import Security

/// The pairing key lives in the login Keychain. Test runs (GROVE_HOME set) use a private file in their own folder.
///
/// macOS ties a Keychain item to the signature of the app that made it. An ad-hoc signature changes with every build, so after an
/// update macOS may ask before Grove can read the key, or refuse. Each pairing therefore gets an item of its own, named in the task
/// file: an old item that cannot be read or removed never stands in the way of pairing again.
struct KeyStore: Sendable {
    struct Failure: Error {}
    private let file: URL?
    private let getName: @Sendable () -> String?
    private let setName: @Sendable (String?) -> Void

    @MainActor init(folder: URL, store: Store) {
        let standard = ProcessInfo.processInfo.environment["GROVE_HOME"] == nil && Bundle.main.bundleURL.pathExtension == "app"
        file = standard ? nil : folder.appendingPathComponent("test-key")
        let name = Name(store)
        getName = { name.value }
        setName = { name.value = $0 }
    }

    /// Readable from any thread, written through to the task file.
    private final class Name: @unchecked Sendable {
        private let lock = NSLock()
        private var now: String?
        private let store: Store
        @MainActor init(_ s: Store) { store = s; now = s.meta("key") }
        var value: String? {
            get { lock.withLock { now } }
            set {
                lock.withLock { now = newValue }
                MainActor.assumeIsolated { store.setMeta("key", newValue) }
            }
        }
    }

    private func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.grove.mac", kSecAttrAccount: name] }

    /// Nil: never paired. Throws: there was a pairing, but its key cannot be read. May wait for the person, so call it off the main thread.
    func load() throws -> Data? {
        if let file {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            guard let d = try? Data(contentsOf: file), d.count == 32 else { throw Failure() }
            return d
        }
        guard let name = getName() else { return nil }
        var out: CFTypeRef?
        let s = SecItemCopyMatching(query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &out)
        guard s == errSecSuccess, let d = out as? Data, d.count == 32 else { throw Failure() }
        return d
    }

    func save(_ d: Data) throws {
        if let file {
            guard FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600]) else { throw Failure() }
            return
        }
        let old = getName(), name = "pairing-" + UUID().uuidString.lowercased().prefix(8)
        let add = query(name).merging([kSecValueData: d, kSecAttrLabel: "Grove pairing", kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw Failure() }
        setName(name)
        if let old { SecItemDelete(query(old) as CFDictionary) }
    }

    func delete() {
        if let file { try? FileManager.default.removeItem(at: file); return }
        if let old = getName() { SecItemDelete(query(old) as CFDictionary) }
        setName(nil)
    }
}
