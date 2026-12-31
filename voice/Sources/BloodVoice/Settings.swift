import Foundation

/// The user's choices, for the whole app. They are in settings.json, which other parts of Blood Drive read and
/// write too: a missing or bad value means the default, and keys that this program does not know stay.
/// Command line options change them for one run. No secret belongs here: the Gemini key stays in the Keychain.
struct Settings: Equatable {
    enum Mode: String, Codable, CaseIterable { case local, gemini, text }
    enum Actions: String, Codable, CaseIterable { case practice, apps }
    enum Interrupt: String, Codable, CaseIterable { case instant, natural }

    /// local: everything on this Mac. gemini: Gemini Live. text: typed, no sound.
    var mode = Mode.local
    /// Any model that Ollama has. Used by the local and text modes.
    var llm = "gemma4:e4b-mlx"
    /// Where `llm` runs. Kept as it is written, also if it is not known here: a wrong value must stop with a message
    /// and never fall back to another service. Voice only supports Ollama so far.
    var llmProvider = "ollama"
    /// "alba" starts to talk soonest. `BloodVoice voices` lists the others.
    var localVoice = "alba"
    var geminiModel = "gemini-live-duplex-1"
    var geminiVoice = "Fola"
    /// Gemini only. instant: this Mac cuts the sound. natural: Gemini decides when to stop talking.
    var geminiInterrupt = Interrupt.instant
    /// practice: actions are only printed. apps: Blood Drive does them, in any app that the user allows.
    var actions = Actions.apps
    /// How fast the local voice talks. 1 is normal.
    var localSpeed = 1.0
    static let speeds = 0.7...1.5
    /// If the small flying mascot may appear. The Fang part of the app reads this.
    var fang = true
    /// A heartbeat when the microphone goes on, and another when it goes off.
    var micSounds = true
    /// Asks GitHub once a day for the number of the newest version.
    var checkUpdates = true

    /// Stops the talk from any app.
    var stopShortcut = Shortcut.standard
    /// When the background app asks before an action.
    enum Confirm: String, CaseIterable { case risky, every }
    var confirm = Confirm.risky
    enum KeepRecords: String, CaseIterable { case off, days30 = "30_days", forever }
    var keepRecords = KeepRecords.days30
    /// Starts and ends a talk from any app. Nil if it is off.
    var talkShortcut: Shortcut? = standardTalk
    /// The shortcut that starts a talk. The one that stops everything wins if both are the same.
    var talkKey: Shortcut? { mode == .text || talkShortcut == stopShortcut ? nil : talkShortcut }
    static let standardTalk = Shortcut("control+option+b")!

    static let file = supportFolder.appendingPathComponent("settings.json")
    /// BLOOD_DRIVE_DIR replaces it for tests, as in the background app.
    static let supportFolder = ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Blood Drive")

    static var socket: String { supportFolder.appendingPathComponent("control.sock").path }

    static func load(from url: URL = file) -> Settings {
        var settings = Settings()
        for (key, value) in read(url) {
            guard let name = names.first(where: { $0.replacingOccurrences(of: "-", with: "_") == key }) else { continue }
            let text: String
            if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { text = value as? Bool == true ? "on" : "off" } else { text = "\(value)" }
            try? settings.set(name, text)
        }
        return settings
    }

    /// Changes one setting in the file and nothing else.
    static func save(_ name: String, _ value: String, to url: URL = file) throws {
        var checked = Settings()
        try checked.set(name, value)
        let new: Any = switch name {
        case "fang": checked.fang
        case "mic-sounds": checked.micSounds
        case "check-updates": checked.checkUpdates
        case "speed": checked.localSpeed
        default: value
        }
        try write(name.replacingOccurrences(of: "-", with: "_"), new, to: url)
    }

    static func isOn(_ key: String, in url: URL = file) -> Bool { read(url)[key] as? Bool == true }

    static func write(_ key: String, _ value: Any, to url: URL = file) throws {
        // A new file would lose the list of blocked apps, and Blood Drive would then act in them.
        guard var all = all(in: url) else {
            throw Problem("The settings file is damaged, so nothing was saved. Repair or delete \(url.path).")
        }
        all[key] = value
        try makePrivateFolder(url.deletingLastPathComponent())
        // A new file takes the place of the old one, so nobody reads half a file.
        let new = url.appendingPathExtension("new-\(getpid())")
        let data = try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])
        guard FileManager.default.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(new.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: new)
            throw Problem("The settings could not be saved in \(url.path).")
        }
    }

    private static func read(_ url: URL) -> [String: Any] { all(in: url) ?? [:] }

    /// Nil if the file is there but damaged.
    static func all(in url: URL = file) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Nil if the file or the value is damaged: then nothing is recorded and nothing is deleted.
    static func recordRule(in url: URL = file) -> KeepRecords? {
        guard let all = all(in: url) else { return nil }
        guard let value = all["keep_records"] else { return Settings().keepRecords }
        return (value as? String).flatMap(KeepRecords.init)
    }

    /// Stops before a model name can go to the wrong service.
    func checkProvider() throws {
        guard mode == .gemini || llmProvider == "ollama" else {
            throw Problem("Voice can't use the AI service \(llmProvider) yet. Choose a model on this Mac in Settings.")
        }
    }

    /// Every setting and its value, as text.
    var list: [(String, String)] {
        [("mode", mode.rawValue), ("llm", llm), ("llm-provider", llmProvider), ("voice", localVoice), ("speed", "\(localSpeed)"), ("gemini-model", geminiModel),
         ("gemini-voice", geminiVoice), ("gemini-interrupt", geminiInterrupt.rawValue), ("actions", actions.rawValue), ("fang", fang ? "on" : "off"), ("mic-sounds", micSounds ? "on" : "off"), ("check-updates", checkUpdates ? "on" : "off"),
         ("stop-shortcut", stopShortcut.text), ("confirm", confirm.rawValue), ("keep-records", keepRecords.rawValue), ("talk-shortcut", talkShortcut?.text ?? "off")]
    }

    static let names = ["mode", "llm", "llm-provider", "voice", "speed", "gemini-model", "gemini-voice", "gemini-interrupt", "actions", "fang", "mic-sounds", "check-updates",
                        "stop-shortcut", "confirm", "keep-records", "talk-shortcut"]

    mutating func set(_ name: String, _ value: String) throws {
        func pick<T: RawRepresentable & CaseIterable>(_: T.Type) throws -> T where T.RawValue == String {
            guard let v = T(rawValue: value) else {
                let all = T.allCases.map(\.rawValue).joined(separator: ", ")
                throw Problem("\(name) must be one of: \(all)")
            }
            return v
        }
        switch name {
        case "mode": mode = try pick(Mode.self)
        case "llm" where !value.isEmpty: llm = value
        case "llm-provider" where !value.isEmpty: llmProvider = value
        case "voice" where !value.isEmpty: localVoice = value
        case "speed":
            guard let speed = Double(value), Settings.speeds.contains(speed) else { throw Problem("speed must be from 0.7 to 1.5") }
            localSpeed = speed
        case "fang":
            guard ["on", "off"].contains(value) else { throw Problem("fang must be on or off") }
            fang = value == "on"
        case "mic-sounds":
            guard ["on", "off"].contains(value) else { throw Problem("mic-sounds must be on or off") }
            micSounds = value == "on"
        case "check-updates":
            guard ["on", "off"].contains(value) else { throw Problem("check-updates must be on or off") }
            checkUpdates = value == "on"
        case "stop-shortcut":
            guard let key = Shortcut(value) else { throw Problem("stop-shortcut must be like control+option+escape") }
            stopShortcut = key
        case "talk-shortcut":
            guard value == "off" || Shortcut(value) != nil else { throw Problem("talk-shortcut must be off, or like control+option+b") }
            talkShortcut = Shortcut(value)
        case "confirm": confirm = try pick(Confirm.self)
        case "keep-records": keepRecords = try pick(KeepRecords.self)
        case "gemini-model": geminiModel = value
        case "gemini-voice": geminiVoice = value
        case "gemini-interrupt": geminiInterrupt = try pick(Interrupt.self)
        // Versions up to 0.3 had only Calculator, and called it that.
        case "actions": actions = value == "calculator" ? .apps : try pick(Actions.self)
        default: throw Problem("Unknown setting \(name). Settings: \(Settings.names.joined(separator: ", "))")
        }
    }
}

/// The background app refuses to start if other users can open its folder.
func makePrivateFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}
