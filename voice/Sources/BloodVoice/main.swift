import Foundation
import KokoroTTS

let usage = """
    usage: BloodVoice [COMMAND] [--SETTING VALUE ...]
      (no command)          talk, or type when mode is text
      app                   show the icon in the menu bar, as the app does
      settings              show the settings
      window                open the Settings window
      set SETTING VALUE     save a setting
      models                list the models that Ollama has
      voices                list the voices for local mode
      bench COUNT           measure the answer and the interruption, without sound
      parts                 see if the downloaded app has all its files
    settings: \(Settings.names.joined(separator: ", "))
    """

setvbuf(stdout, nil, _IOLBF, 0)
do {
    try await run(Array(CommandLine.arguments.dropFirst()))
} catch {
    log("\(error)")
    exit(1)
}

func run(_ arguments: [String]) async throws {
    var settings = Settings.load()
    var words: [String] = []
    var rest = arguments[...]
    while let word = rest.popFirst() {
        guard word.hasPrefix("--") else { words.append(word); continue }
        guard let value = rest.popFirst() else { throw Problem(usage) }
        try settings.set(String(word.dropFirst(2)), value)
    }
    switch (words.first, words.count) {
    // Finder starts the app without a command and without a terminal.
    case (nil, _) where Bundle.main.bundleIdentifier != nil && isatty(0) == 0, ("app", 1): await VoiceApp.run()
    case (nil, _):
        try settings.checkProvider()
        if settings.mode == .text { try await type(settings) } else { await VoiceApp.run(terminal: settings) }
    case ("settings", 1): settings.list.forEach { print("\($0.0): \($0.1)") }
    case ("window", 1): await SettingsWindow.show()
    case ("window", 2) where words[1] == "reports": await SettingsWindow.show(.reports)
    case ("window", 2) where words[1] == "safety": await SettingsWindow.show(.safety)
    case ("window", 2) where words[1] == "claude": await SettingsWindow.show(.assistants)
    case ("set", 3): try Settings.save(words[1], words[2])
    case ("models", 1): try await Chat.models().forEach { print($0) }
    case ("voices", 1): try await LocalVoice.names().forEach { print($0) }
    case ("parts", 1): try checkParts()
    case ("echo", 1): try await echoTest { try makeEngine(settings, $0, PracticeControl()) }
    case ("bench", 2):
        guard let count = Int(words[1]), (1...50).contains(count), settings.mode != .text else {
            throw Problem("bench needs a count from 1 to 50, and mode local or gemini.")
        }
        try settings.checkProvider()
        // The benchmark never presses a real button.
        try await bench({ try makeEngine(settings, $0, PracticeControl()) }, label: settings.mode.rawValue, count: count)
    default: throw Problem(usage)
    }
}

func makeEngine(_ settings: Settings, _ speaker: Speaker, _ control: Control, after before: LocalEngine? = nil) throws -> Engine {
    settings.mode == .gemini
        ? GeminiEngine(settings, speaker: speaker, control: control, key: try GeminiEngine.readKey(),
                       meter: Meter(path: Settings.socket))
        : LocalEngine(settings, speaker: speaker, control: control, after: before)
}

func makeControl(_ settings: Settings) -> Control {
    guard settings.actions != .practice else { return PracticeControl() }
    do { return try SocketControl(path: Settings.socket, runner: TaskRunner.findClient().map(TaskRunner.init)) } catch {
        log("\(error) It can talk, but not act.")
        return NoControl()
    }
}

func showActions(_ settings: Settings) {
    print(settings.actions == .practice
        ? "Practice: actions are only printed. To do them, use --actions apps."
        : "Blood Drive can act in your apps.")
}

func type(_ settings: Settings) async throws {
    let chat = Chat(model: settings.llm, mode: .text, meter: Meter(path: Settings.socket))
    let control = makeControl(settings)
    control.session = chat.session
    chat.understands = { control.understands($0, before: $1) }
    Marks.shared.changed = { $0.forEach { print("\($0.number)  \($0.name.isEmpty ? "(no name)" : $0.name)") } }
    print("Text only (\(settings.llm)). An empty line quits.")
    showActions(settings)
    while true {
        print("> ", terminator: "")
        fflush(stdout)
        guard let line = readLine(), !line.isEmpty else { return }
        _ = try await chat.reply(to: line, say: { print($0 == quietly ? "Done." : $0, terminator: ""); fflush(stdout) }, act: { runTool($0, $1, said: $2, control: control, say: { print($0) }) })
        print()
    }
}

/// package.sh runs this, because a voice that misses its files ends the whole program at its first word.
func checkParts() throws {
    let name = "Qwen3Speech_KokoroTTS.bundle"
    guard let found = Bundle(path: "/nowhere/\(name)"), found.bundleURL.resolvingSymlinksInPath().path.hasPrefix(Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/") else {
        throw Problem("\(name) is not in this app.")
    }
    // Every sound gets a number of its own, so that the answer shows if the library used the list.
    let vocab = Dictionary(uniqueKeysWithValues: zip((32...0x2FF).compactMap { UnicodeScalar($0).map { String(Character($0)) } }, 3...))
    let phonemizer = KokoroPhonemizer(vocab: vocab)
    for (language, word) in [("fr", "bonjour"), ("pt", "obrigado"), ("hi", "नमस्ते")] {
        guard let file = found.url(forResource: "dict_\(language)", withExtension: "json"),
              let sounds = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))[word],
              phonemizer.tokenize(word, language: language).dropFirst().dropLast() == sounds.compactMap({ vocab[String($0)] })[...] else {
            throw Problem("The list of words for \(language) does not work.")
        }
        print("\(language): \(word) is \(sounds)")
    }
}
