import AppKit
import Carbon

/// The user's choice and the hot key that actually registered can differ.
/// Keep the default usable while the user frees the macOS shortcut.
@MainActor
final class AreaShortcut {
    enum Key: UInt32, CaseIterable {
        case option = 4
        case shift = 0x104

        var label: String { self == .shift ? "⇧⌘4" : "⌥⌘4" }
        var modifiers: NSEvent.ModifierFlags {
            self == .shift ? [.shift, .command] : [.option, .command]
        }
        var carbonFlags: UInt32 { UInt32(cmdKey | (self == .shift ? shiftKey : optionKey)) }
    }

    enum Availability { case free, system, unknown }
    enum Issue: Equatable { case system, unknown, occupied, releaseFailed }

    private static let preference = "useShiftCommand4ForArea"
    private let defaults: UserDefaults
    private let check: (Key) -> Availability
    private let register: (Key) -> Bool
    private let unregister: (Key) -> Bool
    private(set) var wantsShift: Bool
    private(set) var active: Key?
    private(set) var issue: Issue?

    init(defaults: UserDefaults, check: @escaping (Key) -> Availability,
         register: @escaping (Key) -> Bool, unregister: @escaping (Key) -> Bool) {
        self.defaults = defaults
        self.check = check
        self.register = register
        self.unregister = unregister
        wantsShift = defaults.bool(forKey: Self.preference)
    }

    convenience init(handlerReady: @escaping () -> Bool) {
        let keys = AreaHotKeys()
        self.init(defaults: .standard, check: { keys.availability($0) },
                  register: { handlerReady() && keys.register($0) },
                  unregister: { keys.unregister($0) })
    }

    func setWantsShift(_ enabled: Bool) {
        wantsShift = enabled
        defaults.set(enabled, forKey: Self.preference)
        refresh()
    }

    func refresh() {
        issue = nil
        if wantsShift {
            switch check(.shift) {
            case .system: issue = .system
            case .unknown: issue = .unknown
            case .free:
                if active == .shift { return }
                if register(.shift) {
                    if active == .option && !unregister(.option) {
                        _ = unregister(.shift)
                        issue = .releaseFailed
                        return
                    }
                    active = .shift
                    return
                }
                issue = .occupied
            }
        }

        // Release Shift even if Option is unavailable. In particular, never
        // keep handling a shortcut the user gave back to macOS.
        if active == .shift {
            guard unregister(.shift) else { issue = .releaseFailed; return }
            active = nil
        }
        if active == .option { return }
        if check(.option) != .system && register(.option) {
            active = .option
        } else if issue == nil {
            issue = .occupied
        }
    }

    func accepts(_ key: Key) -> Bool {
        guard active == key else { return false }
        if key == .shift {
            refresh()
            return wantsShift && active == .shift && issue == nil
        }
        return true
    }

    func shutdown() {
        if let active, unregister(active) { self.active = nil }
    }
}

@MainActor
private final class AreaHotKeys {
    private var refs: [AreaShortcut.Key: EventHotKeyRef] = [:]

    func availability(_ key: AreaShortcut.Key) -> AreaShortcut.Availability {
        var value: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&value) == noErr,
              let keys = value?.takeRetainedValue() as? [[String: Any]] else { return .unknown }
        return SystemShortcuts.availability(key, in: keys)
    }

    func register(_ key: AreaShortcut.Key) -> Bool {
        if refs[key] != nil { return true }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x44534854, id: key.rawValue)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_4), key.carbonFlags, id,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard result == noErr, let ref else { return false }
        refs[key] = ref
        return true
    }

    func unregister(_ key: AreaShortcut.Key) -> Bool {
        guard let ref = refs[key] else { return true }
        guard UnregisterEventHotKey(ref) == noErr else { return false }
        refs[key] = nil
        return true
    }
}

enum SystemShortcuts {
    // CopySymbolicHotKeys reports Carbon modifiers. Match the whole chord,
    // including Control, so the separate clipboard shortcut never blocks us.
    static func availability(_ key: AreaShortcut.Key, in entries: [[String: Any]]) -> AreaShortcut.Availability {
        let mask = UInt32(cmdKey | optionKey | shiftKey | controlKey | kEventKeyModifierFnMask)
        for entry in entries {
            guard let code = entry[kHISymbolicHotKeyCode as String] as? Int, code == kVK_ANSI_4 else { continue }
            guard let enabled = entry[kHISymbolicHotKeyEnabled as String] as? Bool else { return .unknown }
            if !enabled { continue }
            guard let flags = entry[kHISymbolicHotKeyModifiers as String] as? UInt32 else { return .unknown }
            if flags & mask == key.carbonFlags { return .system }
        }
        return .free
    }
}
