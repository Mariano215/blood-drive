import AppKit
import Foundation

/// Sends actions to Blood Drive. `stop` cancels everything that has not run yet.
protocol Control: AnyObject {
    func press(_ names: [String]) -> String
    func open(_ app: String) -> String
    func stop()
    /// The talk that asks, as the cost meter knows it, so that a report can put both together.
    var session: String? { get set }
}

let pressTool: [String: Any] = [
    "name": "press_buttons",
    "description": "Presses buttons in the Calculator app, in order. It opens Calculator by itself. Use the names 0 to 9, Add, Subtract, Multiply, Divide, Point, Equals, Clear.",
    "parameters": [
        "type": "object",
        "properties": ["names": ["type": "array", "items": ["type": "string"], "description": "Button names in order"]],
        "required": ["names"],
    ] as [String: Any],
]

let calculatorButtons = Set((0...9).map(String.init) + ["Add", "Subtract", "Multiply", "Divide", "Point", "Equals", "Clear"])

let openTool: [String: Any] = [
    "name": "open_app",
    "description": "Opens an installed Mac app, or brings it to the front.",
    "parameters": [
        "type": "object",
        "properties": ["app": ["type": "string", "description": "The app's name, such as Calculator"]],
        "required": ["app"],
    ] as [String: Any],
]

let tools = [openTool, pressTool]

/// Runs a tool that the model chose, but only if the user's own words ask for it.
func runTool(_ name: String, _ arguments: Any?, said: String, control: Control) -> String {
    if tookItBack(said) { return "refused: the user took it back. Do nothing." }
    switch name {
    case "press_buttons":
        guard asksForCalculator(said) else { return "refused: the user did not ask for Calculator. Answer without it." }
        let names = buttonNames(arguments)
        // All or nothing: a model once put the word "no" from a correction between the buttons.
        if let odd = names.first(where: { !calculatorButtons.contains($0) }) {
            return "error: nothing was pressed, because \(odd) is not a button. Call press_buttons once more with only the final version."
        }
        let signs: Set = ["Add", "Subtract", "Multiply", "Divide"]
        if zip(names, names.dropFirst()).contains(where: { signs.contains($0) && signs.contains($1) }) {
            return "error: nothing was pressed, because two signs follow each other. Ask the user to say the sum again."
        }
        return control.press(names)
    case "open_app":
        let app = toolArguments(arguments)["app"] as? String ?? ""
        guard asksToOpen(said) else { return "refused: the user did not ask to open an app. Answer without it." }
        switch Apps.match(app, said: said, installed: Apps.installed()) {
        case .one(let name): return control.open(name)
        case .several(let names): return "error: several apps fit. Ask which one: \(names.prefix(4).joined(separator: ", "))"
        case .none: return "error: no installed app has that name. Ask which app they mean."
        }
    default: return "error: no such tool"
    }
}

func asksToOpen(_ text: String) -> Bool {
    let lower = text.lowercased()
    return ["open", "launch", "start", "bring up", "show", "switch to"].contains { lower.contains($0) }
}

/// Small models sometimes press buttons for a question that has nothing to do with Calculator.
/// This does not trust the model: the user's own words must ask for it.
func asksForCalculator(_ text: String) -> Bool {
    let words = ["calculat", "press", "button", "type", "enter", "clear", "push", "tap", "hit"]
    let lower = text.lowercased()
    return words.contains { lower.contains($0) }
}

/// The user wants a sum in Calculator, so the answer must come from there and not from the model.
func asksForSum(_ text: String) -> Bool {
    let numbers: Set = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    let signs = ["times", "plus", "minus", "multipl", "divide", "add", "subtract"]
    let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return asksForCalculator(text) && !tookItBack(text)
        && words.filter { numbers.contains($0) || $0.allSatisfy(\.isNumber) }.count > 1
        && (words.contains { word in signs.contains { word.hasPrefix($0) } } || text.contains { "+*/×÷−".contains($0) })
}

/// Speech that is not meant for the assistant gets no answer. Typed text is always meant for it.
func instructions(for mode: Settings.Mode) -> String {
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
    You can open an app with open_app. \
    You can press buttons in Calculator with press_buttons. Use it only when the user asks for Calculator, and answer everything else yourself. \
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

    func stop() { lock.withLock { stops += 1 } }
}

/// For a talk without the background app. It can answer, but not act.
final class NoControl: Control {
    var session: String?
    static let result = "error: nothing was done, because the Blood Drive background app is not running. Say so, and give no result. Do not try again."
    func press(_ names: [String]) -> String { Self.result }
    func open(_ app: String) -> String { Self.result }
    func stop() {}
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
    /// Nil until it is asked. An older background app refuses an action with a session.
    private var takesSession: Bool?
    /// Gets the app that macOS refused. If it is set, a window shows what to do.
    var refused: ((String) -> Void)?
    /// An action worked.
    var worked: (() -> Void)?

    init(path: String, target: @escaping () -> Int32? = SocketControl.calculator) throws {
        requests = try LineSocket(path: path)
        stops = try LineSocket(path: path)
        self.target = target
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

    private func failure(_ reply: [String: Any], _ app: String) -> String {
        let error = reply["error"] as? [String: Any]
        if error?["code"] as? String == "not_trusted" {
            refused?(app)
            return Permission.result(app, shows: refused != nil)
        }
        // Only the user can change these, so another try can't help.
        let final = ["declined", "blocked_app", "bad_settings"].contains(error?["code"] as? String)
        return "error: \(error?["message"] ?? "it failed")" + (final ? " Do not try again." : "")
    }

    private func send(_ request: [String: Any]) -> [String: Any] {
        // A risky action waits until the user answers Blood Drive's own window. Talking or Stop ends the wait.
        let hint = DispatchWorkItem { log("Waiting for Blood Drive. If it shows a question on the screen, answer it there.") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: hint)
        defer { hint.cancel() }
        do {
            var request = request
            if let session, request["op"] as? String != "list" {
                if takesSession == nil { takesSession = try Reports.features(requests).contains("session") }
                if takesSession == true { request["session"] = session }
            }
            return try requests.ask(request.merging(["id": id()]) { a, _ in a })
        } catch { return ["error": ["message": "\(error)"]] }
    }

    func stop() {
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

    func ask(_ message: [String: Any]) throws -> [String: Any] {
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
                return try JSONSerialization.jsonObject(with: reply) as? [String: Any] ?? [:]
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
