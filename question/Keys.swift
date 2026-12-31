/// What a key means in the question window. Nothing here draws or reads anything, so question/test.swift can test it.
///
/// A Yes by keyboard must come from a person. So a key counts only if macOS says that it comes from a keyboard and not from a
/// program, and only after the keyboard was quiet for a moment while the window has the keys. Somebody who types in
/// another app when the question appears, or when it comes to the front, answers nothing.
struct Keys {
    /// One key that went down.
    struct Press {
        let code: UInt16
        /// With Command, Control, Option or Shift.
        var modified = false
        /// macOS repeats a key that stays down.
        var repeated = false
        /// If it comes from a keyboard, see `isReal`.
        var real = true
        /// In seconds, on any clock that only goes forward.
        let time: Double
    }

    enum Button: Equatable { case no, yes }
    enum Result: Equatable {
        case nothing
        /// The marked button changed.
        case moved
        case answer(Button)
        /// Another program sent the key.
        case refused
    }

    static let quiet = 0.7
    static let tab: UInt16 = 48, space: UInt16 = 49, enter: UInt16 = 36, keypadEnter: UInt16 = 76, escape: UInt16 = 53, left: UInt16 = 123, right: UInt16 = 124

    /// It starts at No each time the window gets the keys.
    private(set) var marked = Button.no
    private var last: Double?
    private var listens = false

    /// The window has the keys now.
    mutating func begin(at time: Double) { self = Keys(); last = time }
    /// Another window has them.
    mutating func end() { self = Keys() }

    mutating func press(_ key: Press) -> Result {
        guard let last else { return .nothing }
        // Only the end of the wait counts, so a person can be fast after it.
        if !listens {
            self.last = key.time
            guard key.time - last >= Self.quiet else { return .nothing }
        }
        if key.modified || key.repeated { return .nothing }
        guard key.real else { return .refused }
        listens = true
        switch key.code {
        case Self.tab: marked = marked == .no ? .yes : .no
        case Self.left: marked = .no
        case Self.right: marked = .yes
        case Self.space, Self.enter, Self.keypadEnter: return .answer(marked)
        case Self.escape: return .answer(.no)
        default: return .nothing
        }
        return .moved
    }

    /// If a key event comes from a keyboard. `sender` is the process that posted it, which macOS writes into the event: 0 for a keyboard.
    /// `state` is the table that it belongs to: 1 is the one of the hardware (kCGEventSourceStateHIDSystemState).
    static func isReal(sender: Int64, state: Int64) -> Bool { sender == 0 && state == 1 }
}
