import Foundation
import Carbon

@MainActor
func checkAreaShortcut() throws {
    typealias Key = AreaShortcut.Key
    let suite = "dev.ringlabs.dirtyshot.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    func systemEntry(_ modifiers: UInt32, enabled: Bool) -> [String: Any] {
        [kHISymbolicHotKeyCode as String: NSNumber(value: kVK_ANSI_4),
         kHISymbolicHotKeyEnabled as String: NSNumber(value: enabled),
         kHISymbolicHotKeyModifiers as String: NSNumber(value: modifiers)]
    }
    let flags = UInt32(cmdKey | shiftKey)
    let unrelated = [systemEntry(flags | UInt32(controlKey), enabled: true), systemEntry(flags, enabled: false)]
    precondition(SystemShortcuts.availability(.shift, in: unrelated) == .free)
    precondition(SystemShortcuts.availability(.shift, in: unrelated + [systemEntry(flags, enabled: true)]) == .system)
    precondition(Key.shift.modifiers == [.command, .shift] && Key.option.modifiers == [.command, .option])
    print("PASS   exact screenshot chord excludes clipboard and disabled shortcuts")

    var shift: AreaShortcut.Availability = .system
    var busy: Set<Key> = []
    var held: Set<Key> = []
    var probes: [Key] = []
    var attempts: [Key] = []
    func launch() -> AreaShortcut {
        AreaShortcut(defaults: defaults, check: { key in
            probes.append(key)
            return key == .shift ? shift : .free
        }, register: { key in
            attempts.append(key)
            precondition(!held.contains(key), "Duplicate shortcut registration")
            if busy.contains(key) { return false }
            held.insert(key)
            return true
        }, unregister: { key in
            precondition(held.remove(key) != nil, "Unregistered an unowned shortcut")
            return true
        })
    }

    var shortcut = launch()
    shortcut.refresh()
    shortcut.refresh()
    precondition(!shortcut.wantsShift && shortcut.active == .option && held == [.option])
    precondition(!shortcut.accepts(.shift) && shortcut.accepts(.option))
    precondition(!probes.contains(.shift) && attempts == [.option])
    print("PASS   default area shortcut leaves Shift-Command-4 alone")

    shortcut.setWantsShift(true)
    precondition(shortcut.wantsShift && shortcut.issue == .system && shortcut.active == .option)
    shift = .unknown
    shortcut.refresh()
    precondition(shortcut.issue == .unknown && attempts == [.option] && held == [.option])
    print("PASS   reserved and unreadable system shortcuts keep the fallback")

    shortcut.shutdown()
    precondition(held.isEmpty)
    shortcut = launch()
    shift = .free
    busy = [.shift]
    shortcut.refresh()
    precondition(shortcut.wantsShift && shortcut.issue == .occupied && shortcut.active == .option)
    precondition(held == [.option] && attempts.contains(.shift))
    print("PASS   pending opt-in survives relaunch and another app owning the key")

    busy = []
    shortcut.refresh()
    let count = attempts.count
    shortcut.refresh()
    precondition(shortcut.active == .shift && shortcut.issue == nil)
    precondition(held == [.shift] && attempts.count == count)
    print("PASS   retry switches to Shift exactly once")

    shift = .system
    busy = [.option]
    precondition(!shortcut.accepts(.shift))
    precondition(shortcut.wantsShift && shortcut.active == nil && held.isEmpty)
    busy = []
    shortcut.refresh()
    precondition(shortcut.active == .option && held == [.option])
    print("PASS   system reclaim releases Shift even when the fallback is busy")

    shift = .free
    shortcut.refresh()
    precondition(held == [.shift])
    shortcut.setWantsShift(false)
    precondition(!shortcut.wantsShift && shortcut.active == .option && held == [.option])
    precondition(!shortcut.accepts(.shift) && shortcut.accepts(.option))
    shortcut.shutdown()
    probes.removeAll()
    shortcut = launch()
    shortcut.refresh()
    precondition(!shortcut.wantsShift && held == [.option] && !probes.contains(.shift))
    shortcut.shutdown()
    precondition(held.isEmpty)
    print("PASS   restoring the default persists and shutdown releases every shortcut")
}
