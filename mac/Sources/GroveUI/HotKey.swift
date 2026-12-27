import AppKit
import Carbon.HIToolbox

public struct HotKey: Equatable {
    var code: UInt32
    var mods: UInt32
    static let candidates = [(kVK_ANSI_G, optionKey), (kVK_Space, optionKey | shiftKey), (kVK_ANSI_G, controlKey | optionKey | cmdKey)].map { HotKey(code: UInt32($0.0), mods: UInt32($0.1)) }
    /// What earlier versions chose by themselves. Someone who still has one of these gets the new default.
    static let retired = [(kVK_Space, controlKey | optionKey), (kVK_Space, optionKey | shiftKey), (kVK_Space, controlKey | shiftKey), (kVK_ANSI_G, controlKey | optionKey | cmdKey)].map { HotKey(code: UInt32($0.0), mods: UInt32($0.1)) }
    static let standard = candidates.first { !$0.usedByMacOS() } ?? candidates[0]

    /// The shortcuts macOS keeps for itself, such as Spotlight and switching keyboards. RegisterEventHotKey does not report these.
    static func systemKeys() -> [[String: Any]] {
        var all: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&all) == noErr else { return [] }
        return all?.takeRetainedValue() as? [[String: Any]] ?? []
    }
    func usedByMacOS(_ keys: [[String: Any]] = HotKey.systemKeys()) -> Bool {
        let mask = cmdKey | optionKey | controlKey | shiftKey
        return keys.contains { k in
            (k[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue == true && (k[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == code
                && ((k[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.intValue ?? 0) & mask == Int(mods)
        }
    }

    init(code: UInt32, mods: UInt32) { self.code = code; self.mods = mods }

    /// Needs at least one of command, option or control, so plain typing is never captured.
    init?(_ e: NSEvent) {
        var m = 0
        if e.modifierFlags.contains(.command) { m |= cmdKey }
        if e.modifierFlags.contains(.option) { m |= optionKey }
        if e.modifierFlags.contains(.control) { m |= controlKey }
        guard m != 0 else { return nil }
        if e.modifierFlags.contains(.shift) { m |= shiftKey }
        self.init(code: UInt32(e.keyCode), mods: UInt32(m))
    }

    var label: String {
        let m = Int(mods)
        return (m & controlKey != 0 ? "\u{2303}" : "") + (m & optionKey != 0 ? "\u{2325}" : "")
            + (m & shiftKey != 0 ? "\u{21E7}" : "") + (m & cmdKey != 0 ? "\u{2318}" : "") + (HotKey.name(code).count > 1 ? " " : "") + HotKey.name(code)
    }

    private static func name(_ code: UInt32) -> String {
        let fixed: [Int: String] = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Escape: "Esc", kVK_LeftArrow: "Left",
                                    kVK_RightArrow: "Right", kVK_UpArrow: "Up", kVK_DownArrow: "Down", kVK_Delete: "Delete"]
        if let n = fixed[Int(code)] { return n }
        // Read the letter from the current keyboard layout.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, chars = [UniChar](repeating: 0, count: 4), n = 0
        data.withUnsafeBytes { p in
            _ = UCKeyTranslate(p.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return s.isEmpty ? "Key \(code)" : s
    }
}

/// One system-wide shortcut. Uses the Carbon call because it needs no accessibility permission.
@MainActor
final class HotKeyCenter {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var action: () -> Void = {}

    /// Returns false when another app already owns the combination.
    func set(_ key: HotKey, _ action: @escaping () -> Void) -> Bool {
        clear()
        guard !key.usedByMacOS() else { return false }
        HotKeyCenter.action = action
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKeyCenter.action() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        return RegisterEventHotKey(key.code, key.mods, EventHotKeyID(signature: 0x47525645, id: 1), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref) == noErr
    }

    func clear() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
