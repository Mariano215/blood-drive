import AppKit
import Foundation

/// Sends actions to Blood Drive. `stop` cancels everything that has not run yet.
protocol Control: AnyObject {
    func press(_ names: [String]) -> String
    func open(_ app: String) -> String
    /// Asks an app to quit. Blood Drive's own window always asks the user first.
    func close(_ app: String) -> String
    /// The same after clear words of the user, such as "close Notes". That needs no question.
    func closeAsSaid(_ app: String) -> String
    /// A new sound. It ends a press at once, but not a task or an open question: a cough would then count as a No.
    func stop()
    /// The user said something, or the talk is over. It ends a task too.
    func stopAll()
    /// Waits for the end of the task. `say` is for what the user must know before that.
    func task(_ request: String, say: (String) -> Void) -> TaskEnd
    /// The same for a request that can correct the one before it, such as "no, in Chrome".
    func task(_ request: String, before: String, say: (String) -> Void) -> TaskEnd
    /// The same for words that a model can have changed. They are no Yes to a risky action.
    func rewordedTask(_ request: String, before: String, say: (String) -> Void) -> TaskEnd
    /// The same for a sentence that is for the Mac for sure, so its words may be loose. See `Heard`.
    func looseTask(_ request: Heard, say: (String) -> Void) -> TaskEnd
    /// If the request is an everyday command, such as "scroll down" or "click 12". Those need no model.
    func understands(_ request: String, before: String) -> Bool
    /// A question of Blood Drive is on the screen. The user answers it there, or by voice while they hold the talk key.
    var isAsking: Bool { get }
    /// Answers the open question for the user. The background app takes this only from the voice app, and only for its own requests.
    func answer(_ yes: Bool)
    /// What to say when a question opens.
    var question: String { get }
    /// Runs when such a question opens.
    var asks: (() -> Void)? { get set }
    /// The talk that asks, as the cost meter knows it, so that a report can put both together.
    var session: String? { get set }
}

extension Control {
    func task(_ request: String, before: String, say: (String) -> Void) -> TaskEnd { task(request, say: say) }
    func rewordedTask(_ request: String, before: String, say: (String) -> Void) -> TaskEnd { task(request, before: before, say: say) }
    /// Without the background app nobody sees the window, so it stays a talk.
    func looseTask(_ request: Heard, say: (String) -> Void) -> TaskEnd { .talk }
    func closeAsSaid(_ app: String) -> String { close(app) }
    func understands(_ request: String, before: String) -> Bool { false }
    func answer(_ yes: Bool) {}
    var question: String { questionText }
}

let pressTool: [String: Any] = [
    "name": "press_buttons",
    "description": "Presses buttons in the Calculator app, in order. It opens Calculator by itself. Use whole numbers such as 7 or 5400, and the names Add, Subtract, Multiply, Divide, Percent, Change Sign, Point, Equals, Clear. Percent comes after its number: 20 percent of 50 is 50, Multiply, 20, Percent, Equals.",
    "parameters": [
        "type": "object",
        "properties": ["names": ["type": "array", "items": ["type": "string"], "description": "Button names in order"]],
        "required": ["names"],
    ] as [String: Any],
]

let calculatorButtons = Set((0...9).map(String.init) + ["Add", "Subtract", "Multiply", "Divide", "Percent", "Change Sign", "Point", "Equals", "Clear"])

let openTool: [String: Any] = [
    "name": "open_app",
    "description": "Opens an installed Mac app, or brings it to the front.",
    "parameters": [
        "type": "object",
        "properties": ["app": ["type": "string", "description": "The app's name, such as Calculator"]],
        "required": ["app"],
    ] as [String: Any],
]

let closeTool: [String: Any] = [
    "name": "close_app",
    "description": "Quits a Mac app. Use it only when the user asks to close or quit an app, and not for a window, a tab or a document.",
    "parameters": [
        "type": "object",
        "properties": ["app": ["type": "string", "description": "The app's name, such as Calculator"]],
        "required": ["app"],
    ] as [String: Any],
]

/// The small models on this Mac get these. A task starts another way there, see `kindInstructions`.
let tools = [openTool, closeTool, pressTool]
let allTools = tools + [taskTool]

/// Runs a tool that the model chose, but only if the user's own words ask for it.
func runTool(_ name: String, _ arguments: Any?, said: String, control: Control, say: @escaping (String) -> Void = { _ in }) -> String {
    if tookItBack(said) { return "refused: the user took it back. Do nothing." }
    control.asks = { say(control.question) }
    defer { control.asks = nil }
    switch name {
    case "press_buttons":
        guard asksForCalculator(said) else { return "refused: the user did not ask for Calculator. Answer without it." }
        var names = buttonNames(arguments)
        // All or nothing: a model once put the word "no" from a correction between the buttons.
        if let odd = names.first(where: { !calculatorButtons.contains($0) }) {
            // Another button, such as a square root. A task sees every button in the window.
            if afterCorrection(said) == nil, !odd.isEmpty, !(control is PracticeControl) { return Permission.tell(runTask(said, control, say)) }
            return "error: nothing was pressed, because \(odd) is not a button. Call press_buttons once more with only the final version."
        }
        let signs: Set = ["Add", "Subtract", "Multiply", "Divide"]
        if zip(names, names.dropFirst()).contains(where: { signs.contains($0) && signs.contains($1) }) {
            return "error: nothing was pressed, because two signs follow each other. Ask the user to say the sum again."
        }
        if asksForSum(said), afterCorrection(said) == nil {
            if let missing = missingNumber(names, said: said) {
                return "error: nothing was pressed, because the number \(missing) is missing. Call press_buttons once more with every number."
            }
            guard let placed = withPercentInPlace(names, said: said) else {
                return "error: nothing was pressed, because Percent was there too often. Call press_buttons once more with Percent only after the number that the user called percent."
            }
            names = placed
        }
        // Without it, Calculator shows only the last number, and that would be said as the result.
        if asksForSum(said), !signs.isDisjoint(with: names), let last = names.last, last == "Percent" || Int(last) != nil { names.append("Equals") }
        // Something that is still open there, such as "54 times", would become a part of this sum. "Times three" goes on with the last result.
        if asksForSum(said), !signs.isDisjoint(with: names), !names.contains("Clear"), let first = names.first, Int(first) != nil || first == "Point" { names.insert("Clear", at: 0) }
        let result = control.press(names)
        return asksForSum(said) ? withSumSaid(result, names) : result
    case "open_app":
        let app = toolArguments(arguments)["app"] as? String ?? ""
        guard asksToOpen(said) else {
            if !asksToClose(said), let text = misheard(app, said, "open") { return text }
            return "refused: the user did not ask to open an app. Answer without it."
        }
        return inApp(app, said) { control.open($0) }
    case "close_app":
        let app = toolArguments(arguments)["app"] as? String ?? ""
        // "Windows App" is a name, and not a window.
        guard asksToClose(said) || directRequest(said, installed: Apps.installed)?.tool == "close_app" else {
            if !asksToOpen(said), let text = misheard(app, said, "close") { return text }
            return "refused: the user did not ask to close an app. Answer without it."
        }
        let clear = toolArguments(arguments)["reworded"] as? Bool == true ? nil : directRequest(said, installed: Apps.installed)
        return inApp(app, said) { clear?.tool == "close_app" && clear?.app == $0 ? control.closeAsSaid($0) : control.close($0) }
    case taskName:
        guard asksForTask(said, installed: Apps.installed()) else { return "refused: the user did not ask for a task. Answer without it." }
        return runTask(taskRequest(arguments, said: said), before: toolArguments(arguments)["before"] as? String ?? "", control, say)
    // Only Blood Drive itself calls this, after it understood the words.
    case everydayName:
        let more = toolArguments(arguments)
        return runEveryday(Heard(request: said, before: more["before"] as? String ?? "", marks: [], reworded: more["reworded"] as? Bool ?? false,
                                 loose: more["loose"] as? Bool ?? false, history: more["history"] as? [String] ?? []), control, say)
    default: return "error: no such tool"
    }
}

/// "5,400" as "5400".
func withoutCommas(_ text: String) -> String { text.replacingOccurrences(of: ",(?=[0-9]{3}([^0-9]|$))", with: "", options: .regularExpression) }

/// The numbers that the user called percent, in digits.
func percentNumbers(_ said: String) -> [String] {
    let words = withoutCommas(said.lowercased()).replacingOccurrences(of: "%", with: " percent ")
        .split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init)
    let speller = NumberFormatter()
    speller.locale = Locale(identifier: "en_US")
    speller.numberStyle = .spellOut
    return words.indices.filter { words[$0] == "percent" && $0 > 0 }.compactMap { end in
        if Double(words[end - 1]) != nil { return words[end - 1] }
        let two = words[max(0, end - 2)..<end]
        return [two.joined(separator: "-"), two.joined(separator: " "), words[end - 1]].lazy.compactMap { speller.number(from: $0)?.stringValue }.first
    }
}

/// Small models put Percent after the wrong number, or after each one. The user's own words say where it belongs.
/// Nil if there are too many and the words don't tell which one is right.
func withPercentInPlace(_ names: [String], said: String) -> [String]? {
    guard names.contains("Percent") else { return names }
    let asked = percentNumbers(said), count = said.lowercased().matches(of: #/%|percent/#).count
    var placed: [String] = [], number = "", found = 0
    for name in names.filter({ $0 != "Percent" }) + [""] {
        if name == "Point" || Int(name) != nil { number += name == "Point" ? "." : name } else {
            if asked.contains(number) { placed.append("Percent"); found += 1 }
            number = ""
        }
        if !name.isEmpty { placed.append(name) }
    }
    if asked.count == count, found == count {
        // "Percent of" always multiplies, and a model once divided.
        let signs = placed.indices.filter { ["Add", "Subtract", "Multiply", "Divide"].contains(placed[$0]) }
        if signs.count == 1, said.lowercased().contains(#/(%|percent) of /#) { placed[signs[0]] = "Multiply" }
        return placed
    }
    return names.filter { $0 == "Percent" }.count > count ? nil : names
}

let questionText = "Please answer the question on your screen."
/// With a talk key. It has no "yes" in it, or its echo could be one.
let questionByVoice = "Please answer the question on your screen, or hold the talk key and tell me."

private func runTask(_ request: String, before: String = "", _ control: Control, _ say: (String) -> Void) -> String {
    log("Task: \(request)")
    say("On it.")
    return spoken(control.rewordedTask(request, before: before, say: say))
}

let everydayName = "everyday"
/// The result of a command that the user can see on the screen. Nothing is said then, and the voice plays a short sound.
let quietly = "\u{7}"

private func runEveryday(_ heard: Heard, _ control: Control, _ say: @escaping (String) -> Void) -> String {
    log("Command: \(heard.request)")
    // Some go on with the model, which takes longer.
    let long = DispatchWorkItem { if !control.isAsking { say("On it.") } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: long)
    let end = heard.loose ? control.looseTask(heard, say: say) : control.task(heard.request, before: heard.before, say: say)
    long.cancel()
    return end == .done("Done.") || end == .done("") ? quietly : spoken(end)
}

private func inApp(_ app: String, _ said: String, _ act: (String) -> String) -> String {
    switch Apps.match(app, said: said, installed: Apps.installed()) {
    case .one(let name): act(name)
    case .several(let names): "error: several apps fit. Ask which one: \(names.prefix(4).joined(separator: ", "))"
    case .none: "error: no installed app has that name. Ask which app they mean."
    }
}

/// The model wants to open or close an app that the user named, but no word of theirs says which of the two. Speech to text
/// often gets that one word wrong, and people also say "stop" or "end". So Blood Drive asks, and does nothing yet.
func unsureCall(_ name: String, _ arguments: Any?, said: String, installed: [String] = Apps.installed()) -> (tool: String, app: String)? {
    let words = Set(plain(said).split(separator: " ").map(String.init))
    guard name == "open_app" || name == "close_app", !tookItBack(said), !asksToOpen(said), words.isDisjoint(with: closeVerbs.union(notAnApp)),
          directRequest(said, installed: { installed }) == nil,
          case .one(let app) = Apps.match(toolArguments(arguments)["app"] as? String ?? "", said: said, installed: installed) else { return nil }
    return (name, app)
}

/// The user named the app, so the word before it was probably heard wrong. They can't know that without hearing it.
private func misheard(_ app: String, _ said: String, _ verb: String) -> String? {
    guard case .one(let name) = Apps.match(app, said: said, installed: Apps.installed()) else { return nil }
    return Permission.tell("\(iHeard(said)) To \(verb) it, say: \(verb) \(name).")
}

/// For a request that led to nothing.
func iHeard(_ said: String) -> String { "I heard: \(said.prefix(100)). I did nothing." }

let taskName = "do_task"

/// If the user's words ask for this tool.
func asksFor(_ tool: String, _ said: String) -> Bool {
    switch tool {
    case "open_app": asksToOpen(said)
    case "close_app": asksToClose(said)
    case taskName: asksForTask(said, installed: Apps.installed())
    default: asksForCalculator(said)
    }
}

func asksToOpen(_ text: String) -> Bool {
    hasWord(text, from: ["open", "opens", "opened", "opening", "launch", "start", "bring up", "show", "switch to"])
}

/// A window, a tab or a document is not an app, and to quit the app for it would close too much.
func asksToClose(_ text: String) -> Bool {
    let words = Set(plain(text).split(separator: " ").map(String.init))
    return !words.isDisjoint(with: closeVerbs) && words.isDisjoint(with: notAnApp)
}

private let closeVerbs: Set = ["close", "quit", "exit", "shut"]
private let notAnApp: Set = ["window", "windows", "tab", "tabs", "document", "file", "note", "dialog"]

/// Small models sometimes press buttons for a question that has nothing to do with Calculator.
/// This does not trust the model: the user's own words must ask for it.
func asksForCalculator(_ text: String) -> Bool {
    // "Espresso" has "press" in it.
    hasWord(text, from: ["press", "pressed", "button", "buttons", "type", "enter", "clear", "push", "tap", "hit"]) || plain(text).contains("calculat")
}

/// Whole words only.
private func hasWord(_ text: String, from words: [String]) -> Bool {
    let all = " " + plain(text) + " "
    return words.contains { all.contains(" \($0) ") }
}

/// The user wants a sum in Calculator, so the answer must come from there and not from the model.
func asksForSum(_ text: String) -> Bool {
    let numbers: Set = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    let signs = ["times", "plus", "minus", "multipl", "divide", "add", "subtract", "percent"]
    let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return asksForCalculator(text) && !tookItBack(text)
        && words.filter { numbers.contains($0) || $0.allSatisfy(\.isNumber) }.count > 1
        && (words.contains { word in word == "x" || signs.contains { word.hasPrefix($0) } } || text.contains { "+*/×÷−%".contains($0) })
}

/// Speech that is not meant for the assistant gets no answer. Typed text is always meant for it.
func instructions(for mode: Settings.Mode) -> String {
    let instructions = instructions + (mode == .gemini ? taskInstructions : "")
    let others = """
        You hear everything in the room. Decide first who the words are for. \
        Questions about facts, advice, words, people or numbers, follow-up questions, and requests for this Mac are for you, also without your name. \
        Words to a person or pet, such as a call, family talk, or a request for something in the room that needs hands, and sound from a video are not for you. \
        If they are not for you,
        """
    let examples = """
        Examples: "how deep is the ocean": answer. "who is Elvis": answer. "and the other one": answer. \
        "Lucy carry this box upstairs": \(SkipMark.text). "hi, I am calling about my order": \(SkipMark.text). "welcome back to the show": \(SkipMark.text).
        """
    switch mode {
    case .text: return instructions
    case .local: return instructions + " " + others + " reply with exactly \(SkipMark.text) and nothing else, and use no tool. " + examples
    case .gemini: return instructions + " " + others + " stay silent and use no tool. If you are not sure, answer."
    }
}

private let instructions = """
    You are Blood Drive, a voice assistant that controls this Mac. Talk like a calm, quick colleague. \
    Help with any question. Answer in one or two short spoken sentences unless you are asked for more. No lists, symbols or markdown. \
    You can open an app with open_app and quit one with close_app. \
    You can press buttons in Calculator with press_buttons. Use it only when the user asks for Calculator, and answer everything else yourself. \
    Never say that you can't use an app or press a button. If it is not clear what to do on this Mac, ask one short question. \
    If a press fails or is refused, say why in a few words and do not try it again unless the user asks. If several buttons share a name, ask which one. \
    People say um, like and you know, repeat words and correct themselves. Ignore the filler and never mention it. \
    When they correct themselves, do only the last version: "five times six, no wait, seven" means five times seven. \
    When you press buttons, list every number and operation of the final version, and leave out what was corrected. \
    If they take a request back, do nothing. \
    If you are interrupted, drop what you were saying and listen.
    """

/// Prints the buttons in place of pressing them, at about the speed of the real app.
final class PracticeControl: Control {
    var session: String?
    private let lock = NSLock()
    private var stops = 0
    private(set) var pressed: [String] = []

    func press(_ names: [String]) -> String {
        let start = lock.withLock { stops }
        for (i, name) in names.enumerated() {
            let go = lock.withLock { () -> Bool in
                if stops != start { return false }
                pressed.append(name)
                return true
            }
            if !go { return "stopped after \(i) of \(names.count) presses" }
            log("practice press: \(name)")
            usleep(12_000)
        }
        return Self.result
    }

    /// Every result starts with this.
    static let mark = "practice mode:"
    /// Said in place of the model's own words, because a small model told a user "The result is twenty-five".
    static let spoken = "I'm only practicing, so I didn't open or press anything. You can turn practice off in Settings."
    static let result = "\(mark) nothing was pressed in Calculator. Tell the user that this was only practice, and give no result as if Calculator showed it."

    func open(_ app: String) -> String {
        log("practice open: \(app)")
        return "\(Self.mark) \(app) was not opened. Tell the user that this was only practice."
    }

    func close(_ app: String) -> String {
        log("practice close: \(app)")
        return "\(Self.mark) \(app) was not closed. Tell the user that this was only practice."
    }

    func stop() { lock.withLock { stops += 1 } }
    func stopAll() { stop() }
    let isAsking = false
    var asks: (() -> Void)?
    func task(_ request: String, say: (String) -> Void) -> TaskEnd {
        log("practice task: \(request)")
        return .done(Self.spoken)
    }
}

/// For a talk without the background app. It can answer, but not act.
final class NoControl: Control {
    var session: String?
    static let result = "error: nothing was done, because the Blood Drive background app is not running. Say so, and give no result. Do not try again."
    func press(_ names: [String]) -> String { Self.result }
    func open(_ app: String) -> String { Self.result }
    func close(_ app: String) -> String { Self.result }
    func task(_ request: String, say: (String) -> Void) -> TaskEnd { .failed("The Blood Drive background app is not running.") }
    let isAsking = false
    var asks: (() -> Void)?
    func stop() {}
    func stopAll() {}
}

/// Talks to the Blood Drive background app: one JSON object per line on a Unix socket.
/// Stop has its own connection, so it never waits behind a press.
final class SocketControl: Control {
    private let requests: LineSocket
    private let stops: LineSocket
    private let target: () -> Int32?
    private let stopQueue = DispatchQueue(label: "control.stop", qos: .userInteractive)
    private let lock = NSLock()
    private var nextId = 0
    private var stopCount = 0
    var session: String?
    /// Nil until it is asked. An older background app refuses fields that it does not know.
    private var features: Set<String>?
    private let runner: TaskRunner?
    var asks: (() -> Void)?
    private var questionOpen = false
    var isAsking: Bool { lock.withLock { questionOpen } }
    /// Gets an app that is on the never-touch list. Only the user can change that, in Settings.
    var blocked: ((String) -> Void)?
    /// Gets the app that macOS refused. If it is set, a window shows what to do.
    var refused: ((String) -> Void)?
    /// An action worked.
    var worked: (() -> Void)?

    init(path: String, runner: TaskRunner? = nil, target: @escaping () -> Int32? = SocketControl.calculator) throws {
        requests = try LineSocket(path: path)
        stops = try LineSocket(path: path)
        self.target = target
        self.runner = runner
    }

    static func calculator() -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").first?.processIdentifier
    }

    private func id() -> Int { lock.withLock { nextId += 1; return nextId } }

    func press(_ names: [String]) -> String {
        if target() == nil {
            let opened = open("Calculator")
            if opened.hasPrefix("error") { return opened }
        }
        guard let pid = target() else { return "error: Calculator is not open" }
        let start = lock.withLock { stopCount }
        var pressed = 0
        // Calculator calls its clear button "Clear" while a number is typed and "All Clear" after that.
        for part in names.split(separator: "Clear", omittingEmptySubsequences: false).map(Array.init).enumerated() {
            if part.offset > 0 {
                var cleared = false
                for name in ["Clear", "All Clear"] {
                    guard lock.withLock({ stopCount == start }) else { return "stopped after \(pressed) of \(names.count) presses" }
                    let reply = send(["op": "press", "pid": Int(pid), "names": [name]])
                    if reply["ok"] as? Bool == true { cleared = true }
                    else if (reply["error"] as? [String: Any])?["code"] as? String != "not_found" { return failure(reply, "Calculator") }
                }
                if !cleared { return "error: Calculator has no clear button now" }
                pressed += 1
            }
            if part.element.isEmpty { continue }
            guard lock.withLock({ stopCount == start }) else { return "stopped after \(pressed) of \(names.count) presses" }
            let reply = send(["op": "press", "pid": Int(pid), "names": part.element])
            pressed += reply["pressed"] as? Int ?? 0
            if reply["ok"] as? Bool != true { return failure(reply, "Calculator") + " \(pressed) of \(names.count) buttons were pressed" }
        }
        worked?()
        return "pressed \(pressed) buttons" + (display(pid).map { ". Calculator now shows \($0)" } ?? "")
    }

    /// What Calculator shows, read from the app and not worked out by the model.
    private func display(_ pid: Int32) -> String? {
        let mark = "StandardInputView;value:"
        let controls = send(["op": "list", "pid": Int(pid)])["controls"] as? [[String: Any]] ?? []
        return controls.compactMap { $0["name"] as? String }.first { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)) }
    }

    /// Blood Drive replies when the app has a window. Stop ends the wait, but not an app that already started.
    func open(_ app: String) -> String {
        let reply = send(["op": "open", "app": app])
        guard reply["ok"] as? Bool == true else { return failure(reply, app) }
        worked?()
        return "\(app) is open and in front"
    }

    /// The app can still ask about work that is not saved. Then the error says so.
    func close(_ app: String) -> String { close(app, said: false) }
    func closeAsSaid(_ app: String) -> String { close(app, said: true) }

    private func close(_ app: String, said: Bool) -> String {
        let reply = send(["op": "close", "app": app].merging(said ? ["said": true] : [:]) { a, _ in a })
        guard reply["ok"] as? Bool == true else { return failure(reply, app) }
        worked?()
        return "\(app) is closed"
    }

    private func failure(_ reply: [String: Any], _ app: String) -> String {
        let error = reply["error"] as? [String: Any]
        if error?["code"] as? String == "not_trusted" {
            refused?(app)
            return Permission.result(app, shows: refused != nil)
        }
        switch error?["code"] as? String {
        case "blocked_app":
            blocked?(app)
            return Permission.tell("\(app) is on the list of apps that I don't touch. " + (blocked == nil ? "You can allow it in Settings, under Safety and Privacy." : "I opened Settings, where you can allow it."))
        case "still_open": return Permission.tell("\(app) got the request to close, but it is still open. It may be asking about work that is not saved.")
        case "not_open": return Permission.tell("\(app) is not open.")
        case "declined": return Permission.tell("Okay, I left \(app) alone, because you didn't allow it.")
        case "timeout": return Permission.tell("\(app) is starting, but its window did not appear yet.")
        default: break
        }
        // Only the user can change this, so another try can't help.
        let final = error?["code"] as? String == "bad_settings"
        return "error: \(error?["message"] ?? "it failed")" + (final ? " Do not try again." : "")
    }

    private func send(_ request: [String: Any]) -> [String: Any] {
        // A risky action waits until the user answers Blood Drive's own window. Talking or Stop ends the wait.
        let hint = DispatchWorkItem { log("Waiting for Blood Drive. If it shows a question on the screen, answer it there.") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: hint)
        defer { hint.cancel() }
        do {
            var request = request
            if request["op"] as? String != "list", session != nil || asks != nil {
                if features == nil { features = try Reports.features(requests) }
                if let session, features?.contains("session") == true { request["session"] = session }
                if features?.contains("questions") == true { request["questions"] = true }
                // `runTool` opens only what the user named, and that needs no question.
                if request["op"] as? String == "open", features?.contains("everyday") == true { request["meant"] = true }
            }
            defer { setAsking(false) }
            return try requests.ask(request.merging(["id": id()]) { a, _ in a }) { [self] state in
                setAsking(state == "open")
                if state == "open" { asks?() }
            }
        } catch { return ["error": ["message": "\(error)"]] }
    }

    func task(_ request: String, say: (String) -> Void) -> TaskEnd { task(request, before: "", say: say) }

    /// What this program says when a question opens.
    var question = questionText

    func understands(_ request: String, before: String) -> Bool { runner?.understands(Heard(request: request, before: before, marks: Marks.shared.current())) ?? false }

    func answer(_ yes: Bool) {
        let message: [String: Any] = ["id": id(), "op": "answer", "on": yes]
        stopQueue.async { [stops] in
            do {
                let reply = try stops.ask(message)
                if reply["ok"] as? Bool != true { log("Blood Drive did not take the answer: \((reply["error"] as? [String: Any])?["message"] ?? "no reason")") }
            } catch { log("The answer did not reach Blood Drive: \(error)") }
        }
    }

    func task(_ request: String, before: String, say: (String) -> Void) -> TaskEnd { task(Heard(request: request, before: before, marks: []), say: say) }
    func rewordedTask(_ request: String, before: String, say: (String) -> Void) -> TaskEnd { task(Heard(request: request, before: before, marks: [], reworded: true), say: say) }
    func looseTask(_ request: Heard, say: (String) -> Void) -> TaskEnd { runner == nil ? .talk : task(request, say: say) }

    private func task(_ heard: Heard, say: (String) -> Void) -> TaskEnd {
        guard let runner else { return .failed("The program for longer tasks is not installed.") }
        var told = false
        defer { setAsking(false) }
        let numbers = Marks.shared.version
        var heard = heard
        heard.marks = Marks.shared.current()
        let end = runner.run(heard, waiting: { [self] in
            setAsking(true)
            // Once is enough, because the question itself is on the screen.
            if !told { told = true; say(question) }
        }, goesOn: { [self] in setAsking(false) })
        // The window has changed. If it did not work, the user can try another number.
        if case .done = end { Marks.shared.hide(ifStill: numbers) }
        // The background app says this about an app on its never-touch list.
        if case .failed(let why) = end, why.contains("never touches") { blocked?("") }
        return end
    }

    private func setAsking(_ on: Bool) { lock.withLock { questionOpen = on } }

    func stop() { if runner?.isRunning != true, !isAsking { stopAll() } }

    func stopAll() {
        runner?.stop()
        lock.withLock { stopCount += 1 }
        let message: [String: Any] = ["id": id(), "op": "stop"]
        stopQueue.async { [stops] in
            do { _ = try stops.ask(message) } catch { log("Stop did not reach Blood Drive: \(error)") }
        }
    }
}

final class LineSocket {
    private let path: String
    private var fd: Int32
    private var buffer = Data()

    init(path: String) throws {
        self.path = path
        fd = try Self.connected(path)
    }

    private static func connected(_ path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard fd >= 0, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw Problem("The socket path is too long.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            close(fd)
            throw Problem("Blood Drive is not running in the background (\(path)).")
        }
        return fd
    }

    /// The background app starts again after it got its permission. Then this connects to the new one. It looks before a
    /// request is sent, because a request that was sent may have been done, and must not run twice.
    private func reconnect() throws {
        var byte: UInt8 = 0
        let n = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        guard n == 0 || (n < 0 && errno != EAGAIN) else { return }
        buffer = Data()
        let end = now() + 2
        while true {
            do {
                let new = try Self.connected(path)
                close(fd)
                fd = new
                return
            } catch { if now() > end { throw error } }
            usleep(50_000)
        }
    }

    deinit { close(fd) }

    /// `question` hears "open" and "closed" while Blood Drive asks the user something. The reply comes after that.
    func ask(_ message: [String: Any], question: (String) -> Void = { _ in }) throws -> [String: Any] {
        try reconnect()
        var line = try JSONSerialization.data(withJSONObject: message)
        line.append(10)
        try line.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if n <= 0 { throw Problem("The connection to Blood Drive closed.") }
                sent += n
            }
        }
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let reply = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[(end + 1)...])
                let json = try JSONSerialization.jsonObject(with: reply) as? [String: Any] ?? [:]
                if let state = json["question"] as? String { question(state); continue }
                return json
            }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { throw Problem("The connection to Blood Drive closed.") }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}

/// With BLOOD_VOICE_TIMING set, prints when each stage of an answer finished.
let showTiming = ProcessInfo.processInfo.environment["BLOOD_VOICE_TIMING"] != nil
func mark(_ stage: String) { if showTiming { log(String(format: "time %.3f %@", now(), stage)) } }

func log(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
