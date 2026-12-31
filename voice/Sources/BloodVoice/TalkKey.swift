import Foundation

/// What the talk key does. A short press starts a talk, and the next one ends it. A long press is a talk that lasts as long
/// as the key is down. It knows nothing of the keyboard, the sound or the screen, so that a test can try each case.
struct TalkKey {
    enum Talk { case off, starting, on, answering }
    enum Action { case nothing, start, stop
        /// The key went up before the microphone was on.
        case tooShort
        /// Hear nothing more, but answer what was said.
        case finish
        /// End this answer and listen again.
        case again
        /// The press that started this talk was a short one, so the talk begins a new conversation.
        case fresh
        /// Hear the answer to a question on the screen, and nothing else. The microphone was off.
        case hearAnswer
        /// The key went up after that.
        case endAnswer
    }
    enum Question { case none
        /// About something that the user asked for in this talk. They can answer it by voice while they hold the key.
        case mine
        /// Of an AI assistant, for example. Only the window answers it.
        case other
    }
    /// A press of this many seconds is a long one.
    static let long = 0.5
    /// When the key went down, while it is down.
    private var since: Double?
    /// This press started the talk, so its end can end it.
    private var started = false

    private var answers = false

    /// `question` is what Blood Drive asks on the screen now. The key never ends it.
    mutating func down(at time: Double, _ talk: Talk, question: Question = .none) -> Action {
        // A key that is held can repeat.
        guard since == nil else { return .nothing }
        since = time
        started = false
        answers = question == .mine && talk == .answering
        if answers { return .hearAnswer }
        // With the microphone on, `LocalEngine.holdKey` does the rest.
        if question != .none { return .nothing }
        switch talk {
        case .starting, .on: return .stop
        case .off, .answering:
            started = true
            return talk == .off ? .start : .again
        }
    }

    mutating func up(at time: Double, _ talk: Talk) -> Action {
        defer { since = nil }
        if answers { answers = false; return talk == .answering ? .endAnswer : .nothing }
        guard let since, started else { return .nothing }
        guard time - since >= Self.long else { return .fresh }
        return switch talk {
        case .starting: .tooShort
        case .on: .finish
        case .off, .answering: .nothing
        }
    }
}

/// The conversation of a talk with a long press that ended by itself or was cut by the next one. Only the next long press goes on with it, and only for a minute.
struct KeptTalk<Engine> {
    static var time: Double { 60 }
    private var kept: (engine: Engine, llm: String?, until: Double)?
    mutating func keep(_ engine: Engine, llm: String?, at time: Double) { kept = (engine, llm, time + Self.time) }
    mutating func forget() { kept = nil }
    /// Lets go of it when its time is over.
    mutating func forgetOld(at time: Double) { if let kept, time >= kept.until { self.kept = nil } }
    mutating func take(llm: String?, at time: Double) -> Engine? {
        defer { kept = nil }
        return kept.flatMap { time < $0.until && $0.llm == llm ? $0.engine : nil }
    }
    var isEmpty: Bool { kept == nil }
}

/// The question window of Blood Drive, see question/main.swift. An AI assistant can cause a question too, and this app hears nothing of that one.
enum QuestionWindow {
    static let program = "blood-drive-question"
    static var isOpen: Bool { isRunning(program) }

    static func isRunning(_ program: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(count, 0)).contains { pid in
            var name = [CChar](repeating: 0, count: 64)
            return proc_name(pid, &name, UInt32(name.count)) > 0 && String(cString: name) == program
        }
    }
}

/// What the app and its Settings window, which is another program, tell each other about the talk shortcut.
enum TalkKeyTaken {
    /// The window prints the first when it waits for new keys, and the second after that.
    static let words = ["the window waits for keys", "the window has its keys"]
    private static let name = "talkShortcutTaken"
    /// The shortcut that another app has, or nil.
    static func save(_ shortcut: Shortcut?, in store: UserDefaults = .standard) { store.set(shortcut?.text, forKey: name) }
    static func isTaken(_ shortcut: Shortcut?, in store: UserDefaults = .standard) -> Bool { shortcut != nil && store.string(forKey: name) == shortcut?.text }
}
