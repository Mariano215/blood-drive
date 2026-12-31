import AppKit
import Carbon.HIToolbox

/// A key that works in every app, such as control+option+escape. It is saved as those words.
struct Shortcut: Equatable {
    static let standard = Shortcut("control+option+escape")!
    let text: String
    let code: UInt32
    let modifiers: UInt32

    private static let marks: [(name: String, symbol: String, carbon: Int, flag: NSEvent.ModifierFlags)] = [
        ("control", "⌃", controlKey, .control), ("option", "⌥", optionKey, .option),
        ("shift", "⇧", shiftKey, .shift), ("command", "⌘", cmdKey, .command),
    ]
    /// Places on a US keyboard, which is what macOS reports for a key.
    private static let codes: [String: Int] = {
        var codes = ["escape": kVK_Escape, "space": kVK_Space, "return": kVK_Return, "tab": kVK_Tab, "delete": kVK_Delete,
                     "period": kVK_ANSI_Period, "comma": kVK_ANSI_Comma, "slash": kVK_ANSI_Slash]
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I,
                       kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
                       kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        for (letter, code) in zip("abcdefghijklmnopqrstuvwxyz", letters) { codes[String(letter)] = code }
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (digit, code) in digits.enumerated() { codes["\(digit)"] = code }
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (n, code) in functions.enumerated() { codes["f\(n + 1)"] = code }
        return codes
    }()

    /// Nil if it is not a key we know, or if it would take a key that people type with.
    init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.popLast(), let code = Self.codes[key], Set(parts).count == parts.count,
              parts.allSatisfy({ part in Self.marks.contains { $0.name == part } }) else { return nil }
        let used = Self.marks.filter { parts.contains($0.name) }
        let strong = used.contains { $0.name != "shift" }
        guard strong || (key.hasPrefix("f") && key.count > 1) else { return nil }
        self.text = (used.map(\.name) + [key]).joined(separator: "+")
        self.code = UInt32(code)
        modifiers = UInt32(used.reduce(0) { $0 | $1.carbon })
    }

    init?(code: UInt16, flags: NSEvent.ModifierFlags) {
        guard let key = Self.codes.first(where: { $0.value == Int(code) })?.key else { return nil }
        self.init((Self.marks.filter { flags.contains($0.flag) }.map(\.name) + [key]).joined(separator: "+"))
    }

    /// Such as ⌃⌥Esc.
    var symbols: String {
        let key = text.split(separator: "+").last.map(String.init) ?? ""
        let names = ["escape": "Esc", "period": ".", "comma": ",", "slash": "/"]
        return Self.marks.filter { modifiers & UInt32($0.carbon) != 0 }.map(\.symbol).joined() + (names[key] ?? key.capitalized)
    }
}

extension Shortcut {
    /// The shortcuts of macOS itself that are turned on now, such as for a picture of the screen.
    static func ofMacOS() -> [(code: Int, modifiers: Int)] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return keys.compactMap { key in
            guard key[kHISymbolicHotKeyEnabled] as? Bool == true, let code = key[kHISymbolicHotKeyCode] as? Int, let modifiers = key[kHISymbolicHotKeyModifiers] as? Int else { return nil }
            return (code, modifiers)
        }
    }

    /// Why this shortcut can't be the one for `name`, as a sentence for the user. Nil if it can.
    func problem(for name: String, _ settings: Settings, macOS: [(code: Int, modifiers: Int)] = ofMacOS()) -> String? {
        if self == Shortcut("control+option+a") { return "Blood Drive needs \(symbols) for its questions." }
        if name == "stop-shortcut" { return self == settings.talkShortcut ? "\(symbols) already starts a talk." : nil }
        if self == settings.stopShortcut { return "\(symbols) already stops everything." }
        // macOS counts F1 to F12 as pressed together with fn. For a letter, fn makes another shortcut.
        let fn = text.contains(#/(^|\+)f[0-9]+$/#) ? 0x20000 : 0
        return macOS.contains { $0.code == Int(code) && $0.modifiers & ~fn == Int(modifiers) } ? "macOS uses \(symbols) for something else." : nil
    }
}

/// Takes shortcuts from all apps. macOS needs no permission for this.
@MainActor
final class HotKey {
    enum Name: UInt32 { case stop = 1, talk }
    var pressed: (Name) -> Void = { _ in }
    var released: (Name) -> Void = { _ in }
    private var keys: [Name: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    func register(_ shortcut: Shortcut, as name: Name = .stop) throws {
        unregister(name)
        if handler == nil {
            let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
            InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      let name = Name(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
                let me = Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue(), isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                MainActor.assumeIsolated { isDown ? me.pressed(name) : me.released(name) }
                return noErr
            }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var key: EventHotKeyRef?
        // Exclusive, so that two Blood Drives never both start a talk. macOS only says that another app has the key if that app took it like this too.
        let status = RegisterEventHotKey(shortcut.code, shortcut.modifiers, EventHotKeyID(signature: 0x424C_4452, id: name.rawValue),
                                         GetApplicationEventTarget(), name == .talk ? OptionBits(kEventHotKeyExclusive) : 0, &key)
        guard status == noErr else {
            throw Problem("The \(name == .stop ? "stop" : "talk") shortcut \(shortcut.symbols) is used by another app. Choose another one in Settings.")
        }
        keys[name] = key
    }

    func unregister(_ name: Name = .stop) {
        if let key = keys.removeValue(forKey: name) { UnregisterEventHotKey(key) }
    }
}
