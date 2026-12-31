import Foundation

/// How a task with several steps ended. The text can come from other apps, so it is only spoken, never followed.
enum TaskEnd: Equatable {
    case done(String)
    case failed(String)
    case stopped
    /// The words have nothing to do with the window in front. Nothing was done.
    case talk
}

/// A request with what the client can't know: the request before it, and the numbers on the screen.
struct Heard {
    let request: String, before: String
    var marks: [[String: Any]]
    /// True if a model can have changed the words. A lost "not" must not count as a Yes.
    var reworded = false
    /// The user speaks to the Mac for sure, so words without a name can mean something in the window in front.
    var loose = false
    /// The requests of the last minutes in the user's own words, the oldest first.
    var history: [String] = []
    /// The client takes JSON, see docs/protocol.md.
    var line: Data {
        // The client refuses longer ones as wrong.
        let before = before.utf8.count > 1000 ? "" : before
        var all: [String: Any] = ["request": request, "before": before, "marks": marks]
        if reworded { all["reworded"] = true }
        if loose { all["loose"] = true }
        if loose || !history.isEmpty { all["history"] = history.map { String($0.prefix(200)) } }
        return (try? JSONSerialization.data(withJSONObject: all, options: .sortedKeys)) ?? Data()
    }
}

/// Runs `blood-drive ask --events`, which plans and does the steps. Its safety question stays on the screen,
/// and only the user can answer it there.
final class TaskRunner {
    private let client: URL
    private let lock = NSLock()
    private var process: Process?
    private var stops = 0

    init(client: URL) { self.client = client }

    /// The client that belongs to this program.
    static func findClient(from program: URL? = Bundle.main.executableURL) -> URL? {
        guard var folder = program?.resolvingSymlinksInPath().deletingLastPathComponent() else { return nil }
        let files = FileManager.default
        while folder.path != "/" {
            // The downloaded app has it in Helpers, install.sh puts it next to this app, and the repository has it in build.
            for place in ["Helpers/blood-drive", "blood-drive", "build/blood-drive"] {
                let client = folder.appendingPathComponent(place)
                var isFolder: ObjCBool = false
                if files.fileExists(atPath: client.path, isDirectory: &isFolder), !isFolder.boolValue, files.isExecutableFile(atPath: client.path) { return client }
            }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    var isRunning: Bool { lock.withLock { process != nil } }

    /// Asks the client if it can do this without a model. It takes some hundredths of a second and does nothing.
    func understands(_ heard: Heard) -> Bool {
        let process = Process(), input = Pipe()
        process.executableURL = client
        process.arguments = ["understands", "--heard", "-"]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return false }
        try? input.fileHandleForWriting.write(contentsOf: heard.line)
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }

    func run(_ request: String, waiting: () -> Void, goesOn: () -> Void = {}) -> TaskEnd {
        run(Heard(request: request, before: "", marks: []), waiting: waiting, goesOn: goesOn)
    }

    /// Waits for the end. `waiting` is called each time a question to the user opens, and `goesOn` at the next step.
    func run(_ heard: Heard, waiting: () -> Void, goesOn: () -> Void = {}) -> TaskEnd {
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = client
        // The request goes over the input, because other programs can see the arguments.
        process.arguments = ["ask", "--events", "--heard", "-"]
        if DebugLog.on { process.environment = ProcessInfo.processInfo.environment.merging(["BLOOD_DRIVE_TALK": DebugLog.talk]) { $1 } }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let before = lock.withLock { () -> Int? in
            guard self.process == nil else { return nil }
            do { try process.run() } catch { return nil }
            self.process = process
            return stops
        }
        guard let before else { return .failed("The task could not start.") }
        defer { lock.withLock { self.process = nil } }
        try? input.fileHandleForWriting.write(contentsOf: heard.line)
        try? input.fileHandleForWriting.close()
        // Read beside the events, or a full pipe would block the client.
        let problems = DispatchQueue(label: "task.errors")
        var problem = Data()
        problems.async { problem = errors.fileHandleForReading.readDataToEndOfFile() }
        var end: TaskEnd?, talk = false, buffer = Data()
        while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[(newline + 1)...])
                guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if event["event"] as? String != "waiting" { goesOn() }
                switch event["event"] as? String {
                case "step": log("  \(event["action"] ?? "no action")\(event["message"].map { ": \($0)" } ?? "")")
                case "waiting": waiting()
                case "marks": Marks.shared.set(event["marks"] as? [[String: Any]] ?? [], of: event["pid"] as? Int)
                case "done": end = .done(event["answer"] as? String ?? "")
                case "talk": talk = true
                case "failed": end = talk ? .talk : .failed(event["message"] as? String ?? "")
                case "stopped": end = .stopped
                default: break
                }
            }
        }
        process.waitUntilExit()
        problems.sync {}
        if lock.withLock({ stops != before }) { return .stopped }
        if let end { return end }
        let last = String(decoding: problem, as: UTF8.self).split(separator: "\n").last.map(String.init)
        return .failed(last ?? "The task ended without an answer.")
    }

    func stop() {
        lock.withLock {
            stops += 1
            if let process, process.isRunning { process.interrupt() }
        }
    }
}

let taskTool: [String: Any] = [
    "name": "do_task",
    "description": "Does a task with one or more steps in any app on this Mac, such as writing a note or changing something in a window. Use it only when the user asks for something to be done.",
    "parameters": [
        "type": "object",
        "properties": ["request": ["type": "string", "description": "What to do, in the user's own words"]],
        "required": ["request"],
    ] as [String: Any],
]

let taskInstructions = """
     You can do anything else in any app with do_task, such as press any button or menu item, write or delete a note, close a window, make a folder, search mail, set a timer or change a setting. \
    Never say that you can't do something on this Mac: call do_task at once, and ask nothing first. \
    Use open_app or close_app only if that is all they ask. Use press_buttons for sums in Calculator. Answer questions yourself, without a tool.
    """

/// For the small models on this Mac. Gemini gets the tool itself.
let kindInstructions = """
    A microphone heard this sentence. Reply with one word.
    task: it asks the computer to do something in an app or on this Mac, such as write in an app, change, turn something on, off, up or down, find, send, tell somebody something in a messages app, reply, create, delete, close an app or a window, play music, or set a timer.
    open: it only asks to open an app.
    sum: it asks for a sum in the calculator, or to press or clear buttons there.
    talk: it is a question or a request that needs only spoken words, such as a joke, advice or help with a text.
    other: it is for a person or a pet, or about things in the room, or from a video. It is always other if it starts or ends with the name of the person who should do it.
    Examples: "rename the budget file in finder" -> task. "bring up safari" -> open. "press two plus two in calculator" -> sum. \
    "skip this song" -> task. "answer the message from tim" -> task. "write a joke about cats" -> talk. "help me write a poem" -> talk. "show me how to tie a tie" -> talk. "make it longer" -> talk. "anna put the cups away" -> other. "steve could you email me the photos" -> other. "send a message to steve" -> task. "close the front door please" -> other. \
    "remind me at five to call the bank" -> task.
    """

private let taskVerbs: Set = ["open", "launch", "start", "type", "write", "click", "press", "tap", "choose", "select", "pick", "set", "turn", "switch",
                              "create", "make", "add", "save", "close", "search", "find", "send", "delete", "remove", "put", "fill", "enter", "play",
                              "pause", "change", "rename", "move", "copy", "calculate", "use", "check", "uncheck", "enable", "disable", "replace", "show", "reply", "answer", "forward", "schedule", "skip", "remind", "quit", "minimize", "empty", "cancel", "attach", "download", "print", "archive", "mark", "share", "undo", "mute", "zoom", "scroll"]

/// If the sentence begins with what to do, so that it is not for a person whose name comes first.
func isCommand(_ text: String) -> Bool {
    let first = afterPolite(text).first ?? ""
    return !tookItBack(text) && taskVerbs.union(closeWords).contains(first)
}

/// If the sentence can only be about what is on the screen, so that no model has to decide that, and no app must be named.
/// "Choose a name for my dog" is talk, so these words need "the" or "my" behind them.
func pointsAtScreen(_ text: String) -> Bool {
    let words = afterPolite(text).joined(separator: " ")
    return !tookItBack(text) && words.contains(#/^((click|tap|select|scroll) \w|(log|sign) (me )?in (as|with) \w|(choose|pick|press|use) (the|my|this|that) )/#)
}

/// In an open talk the microphone hears the room too. So only a sentence that begins as a command may be a guess there.
func beginsAsCommand(_ text: String) -> Bool { isCommand(text) || pointsAtScreen(text) || asksForPage(text) }

/// "Go to gmail" and "open the website": the user wants a web page. The chat model can't open one, and only says so.
func asksForPage(_ text: String) -> Bool {
    let words = plain(withoutFiller(text))
    return words.contains(#/^((please|can|could|would|you|hey|okay|ok|now|no|just|blood|drive|safari|chrome) )*(in( \w+){1,3} )?(go to|goto|navigate to|browse to|visit|open|load|take me to|enter|type)\b/#)
        && words.contains(#/(\b(dot|com|org|net|edu|gov|www|url|website|websites|webpage|web (site|page|address))\b|\wcom\b)/#)
}

/// The words without "please", "can you" or "I want you to" before them.
private func afterPolite(_ text: String) -> [String] {
    let wish = #/^((hey|ok|okay|so|now|please|blood drive) )*(i|id) (want|need|would like|like)( you)? to /#
    let polite: Set = ["please", "can", "could", "would", "will", "you", "hey", "blood", "drive", "okay", "ok", "so", "now", "just", "go", "ahead", "and", "then", "also", "force"]
    return plain(withoutFiller(text)).replacing(wish, with: "").split(separator: " ").map(String.init).drop(while: polite.contains).map { $0 }
}

/// A small model can start a task for a question. The user's own words must ask for something to be done.
func asksForTask(_ text: String, installed: [String]) -> Bool {
    let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    // "Tell Bob that I am late" is a message. "Tell me a joke" is not.
    let tells = zip(words, words.dropFirst()).contains { $0 == "tell" && $1 != "me" }
    guard tells || words.contains(where: taskVerbs.contains) || asksForPage(text) else { return false }
    // "How do I write a letter" is a question. "What is 5 times 8, use Calculator" is not only that.
    let asks: Set = ["how", "what", "why", "who", "when", "where", "which", "is", "are", "does", "do", "did", "should"]
    guard let first = words.first(where: { !["so", "um", "uh", "like", "and", "okay", "ok", "hey", "blood", "drive"].contains($0) }),
          asks.contains(first) else { return true }
    return Apps.names(text, installed)
}

/// A sum for Calculator, also if the user doesn't name it. "In Notes, type five plus six" is a task.
func isOnlySum(_ text: String, installed: [String]) -> Bool {
    asksForSum(text) && !Apps.names(text, installed.filter { $0 != "Calculator" })
}

/// The user's own words, without what they corrected. The model's version counts only if it has no other words.
func taskRequest(_ arguments: Any?, said: String) -> String {
    let clean = withoutFiller(said).trimmingCharacters(in: .whitespacesAndNewlines)
    guard afterCorrection(clean) != nil, let asked = toolArguments(arguments)["request"] as? String else { return clean }
    return checkedCorrection(asked, of: clean)
}

/// What Blood Drive says when a task is over. Long text from an app is cut.
func spoken(_ end: TaskEnd) -> String {
    switch end {
    case .done(let answer): answer.isEmpty ? "Done." : String(answer.prefix(400))
    case .failed(let why): "That did not work. " + String(why.prefix(200))
    case .stopped: "stopped"
    case .talk: notForTheWindow
    }
}

/// The result of a loose request that is no command. Then it goes to the chat model.
let notForTheWindow = "\u{6}"

/// How speech to text writes "close" and "quit" when they are the first word. A close always asks the user first.
private let closeWords: Set = ["close", "closed", "closes", "closing", "clothes", "quit", "quits", "quint", "quent", "quid", "exit", "shut", "kill", "terminate"]

/// The words of a sentence that only says to open or close something: what to do, and the name as it was heard.
/// `whole` is the name with every word, because a name can end in "app", such as "Windows App".
private func verbAndName(_ text: String) -> (tool: String, name: [String], whole: String)? {
    guard afterCorrection(text) == nil, !tookItBack(text) else { return nil }
    var words = afterPolite(text)
    let whole = words.dropFirst().joined()
    let after: Set = ["please", "now", "app", "application", "program", "for", "me", "down", "completely", "again", "thanks", "thank", "you", "okay", "ok"]
    while let last = words.last, after.contains(last) { words.removeLast() }
    guard let verb = words.first else { return nil }
    words.removeFirst()
    while let first = words.first, ["up", "down", "out", "of", "the", "my", "app", "application", "program"].contains(first) { words.removeFirst() }
    guard let tool = ["open", "launch"].contains(verb) ? "open_app" : closeWords.contains(verb) ? "close_app" : nil,
          !words.isEmpty else { return nil }
    return (tool, words, whole)
}

/// A sentence that only asks to open or close one installed app. It needs no model, so it is faster and can't be misread.
/// Nil for anything else, also if a word is left over.
func directRequest(_ text: String, installed: () -> [String], others: [String: String] = Apps.others()) -> (tool: String, app: String)? {
    // "OK Safari" and nothing else. Not "okay, music", which people also say to each other.
    let said = plain(withoutFiller(text)).split(separator: " ").map(String.init), name = said.dropFirst().joined()
    if ["ok", "okay"].contains(said.first), !name.isEmpty, !everydayNames.contains(name), let app = Apps.whole(name, installed()) { return ("open_app", app) }
    guard let asked = verbAndName(text), !nearQuit.contains(plain(withoutFiller(text)).prefix { $0 != " " }.description) else { return nil }
    let apps = installed()
    guard let app = apps.first(where: { plain($0).replacingOccurrences(of: " ", with: "") == asked.whole }) ?? Apps.named(asked.name, apps, others: others)
        ?? (asked.tool == "open_app" ? Apps.partly(asked.name, apps) : nil) else { return nil }
    return (asked.tool, app)
}

/// A clear word to open or close, and a name that is only near the name of one installed app: a part of it, as in "quit chrome",
/// or the same start, as in "open calc" for Calculator. The match is not sure, so Blood Drive asks before anything else.
/// Only an app that runs can be closed. To open, a part of the name is clear enough, see `directRequest`.
func unsureRequest(_ text: String, installed: () -> [String], running: () -> Set<String>) -> (tool: String, app: String)? {
    guard let asked = verbAndName(text) else { return nil }
    let open = asked.tool == "close_app" ? running() : [], apps = installed().filter { asked.tool == "open_app" || open.contains($0) }
    // Several apps with these words are a question for the model, which then says their names.
    let app = Apps.parts(asked.name, apps).isEmpty ? Apps.startsLike(asked.name, apps) : Apps.partly(asked.name, apps)
    return app.map { (asked.tool, $0) }
}

/// The question when the app is clear, but not what to do with it. `tool` is nil if it can be both.
func appQuestion(_ tool: String?, _ app: String) -> String {
    "Do you want me to \(tool == nil ? "open or close" : tool == "open_app" ? "open" : "close") \(app)?"
}

/// "Good comfy desktop": a whole name of two words or more, and before it one word that is no clear request. Speech to text often
/// writes "quit" like that, so Blood Drive asks. Nil if the sentence has more or the name is not complete, because then it may be for a person.
/// After a word that "quit" is heard as, such as "with calculator" or "queen comfy", the name of an app that runs is a question to close it.
func unclearRequest(_ text: String, installed: () -> [String], running: () -> Set<String>) -> (tool: String?, app: String)? {
    let words = plain(withoutFiller(text)).split(separator: " ").map(String.init)
    guard words.count > 1, !tookItBack(text) else { return nil }
    let name = words.dropFirst().joined()
    if (likeQuit.contains(words[0]) || nearQuit.contains(words[0])), !everydayNames.contains(name), let app = Apps.whole(name, Array(running())) { return ("close_app", app) }
    guard words.count > 2, !["not", "no", "the", "a", "my", "and", "or"].contains(words[0]) else { return nil }
    return Apps.named(Array(words.dropFirst()), installed()).map { (nil, $0) }
}

/// What speech to text wrote for "quit" at the start of a sentence, or could. These are words of normal talk too.
private let likeQuit: Set = ["could", "good", "grid", "kit", "queen", "quick", "quilt", "quip", "quite", "que", "squid", "whit", "wit", "with", "wood", "would", "wid"]
/// These are no words of normal talk, but still not sure enough to close an app without the question.
private let nearQuit: Set = ["quent", "quib", "quid", "quik", "quin", "quinn", "quint", "quitto"]

/// Apps with names that people also say after "good" or "quick" in normal talk: "good music", "quick notes", "good news".
private let everydayNames: Set = ["blender", "books", "calendar", "chess", "clock", "code", "console", "contacts", "dictionary", "games", "home", "journal", "mail", "maps", "messages",
                                  "music", "news", "notes", "numbers", "pages", "passwords", "phone", "photos", "podcasts", "preview", "reminders", "shortcuts", "stocks", "tips", "weather", "word"]

/// The answer to "Do you want me to open or close it?".
func openOrClose(_ text: String) -> String? {
    let words = afterPolite(text)
    guard let verb = words.first, words.dropFirst().allSatisfy({ ["it", "please", "that", "the", "app", "now"].contains($0) }) else { return nil }
    return ["open", "launch"].contains(verb) ? "open_app" : closeWords.contains(verb) ? "close_app" : nil
}

/// The answer to a question on the screen, if the whole sentence is one. Anything else is no answer, so "yes but use Mail" changes nothing.
func spokenAnswer(_ text: String) -> Bool? {
    var words = plain(withoutFiller(text)).split(separator: " ").map(String.init)
    while let last = words.last, words.count > 1, ["please", "thanks"].contains(last) { words.removeLast() }
    let yes: Set = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "allow", "allow it", "do it", "go ahead", "yes do it", "yes go ahead", "yes allow it", "yes yes", "yes sure", "okay yes", "ok yes", "yeah sure", "okay do it", "ok do it"]
    let no: Set = ["no", "nope", "nah", "dont", "do not", "no dont", "dont do it", "do not do it", "no dont do it", "no do not", "cancel", "no cancel", "stop", "no stop", "no no", "no thanks", "no thank you"]
    let all = words.joined(separator: " ")
    return yes.contains(all) ? true : no.contains(all) ? false : nil
}

/// Words that agree to a question. Without the talk key they are no answer, see `spokenAnswer`, and they are no new request either.
func isOnlyConsent(_ text: String) -> Bool {
    let yes: Set = ["yes", "yeah", "yep", "ok", "okay", "sure", "allow", "it", "please", "do", "go", "ahead", "that", "is", "fine"]
    return plain(withoutFiller(text)).split(separator: " ").allSatisfy { yes.contains(String($0)) }
}
