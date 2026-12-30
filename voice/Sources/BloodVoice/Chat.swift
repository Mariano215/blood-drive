import Foundation

/// A conversation with a model that Ollama runs. The local and text modes share it.
final class Chat {
    /// How long Ollama keeps the model after its last use. It needs several GB, so not all day,
    /// but a new load takes 20 seconds or more.
    private static let stays = "30m"
    private let model: String
    private let mode: Settings.Mode
    let session = UUID().uuidString
    private let base = URL(string: "http://127.0.0.1:11434")!
    private var messages: [[String: Any]]
    private let lock = NSLock()

    /// The cost meter, if Blood Drive runs. A local model costs nothing, but its tokens are shown there too.
    private let meter: Meter?

    init(model: String, mode: Settings.Mode, meter: Meter? = nil) {
        self.meter = meter
        self.model = model
        self.mode = mode
        messages = [["role": "system", "content": instructions(for: mode)]]
    }

    /// The models in Ollama that can run actions. Cloud models are left out, because local mode keeps everything on this Mac.
    static func models() async throws -> [String] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:11434/api/tags")!)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return usable(json?["models"] as? [[String: Any]] ?? [])
    }

    static func usable(_ models: [[String: Any]]) -> [String] {
        models.compactMap { model in
            guard let name = model["name"] as? String, !name.hasSuffix("cloud"), model["remote_model"] == nil else { return nil }
            let can = model["capabilities"] as? [String]
            return can == nil || can!.contains("tools") ? name : nil
        }.sorted()
    }

    /// Puts the model in memory, without a question to it. An error shows later, when a talk starts.
    static func load(_ model: String) async {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/generate")!)
        request.httpMethod = "POST"
        // The same size as in a talk, or Ollama loads it again.
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "keep_alive": Self.stays, "options": ["num_ctx": 8192]] as [String: Any])
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Forgets the last thing that the user said and everything after it.
    func forgetLastTurn() {
        lock.withLock {
            if let i = messages.lastIndex(where: { $0["role"] as? String == "user" }) { messages.removeSubrange(i...) }
        }
    }

    /// Loads the model and reads the instructions, so the first answer is as fast as later ones.
    func warmUp() async throws {
        _ = try await stream([["role": "system", "content": instructions(for: mode)], ["role": "user", "content": "Hi"]], limit: 1) { _ in }
    }

    /// The sentence without what the user corrected. Small models do this well as a step of its own,
    /// but often press the corrected buttons too if they must do both at once.
    private func corrected(_ text: String) async throws -> String {
        guard afterCorrection(text) != nil, !tookItBack(text) else { return text }
        var out = ""
        _ = try await stream([["role": "system", "content": correctionInstructions], ["role": "user", "content": text]],
                             limit: 100, tools: false) { out += $0 }
        return checkedCorrection(out, of: text)
    }

    /// Answers `text`. Sends the answer in pieces to `say`, and runs tools through `act`.
    /// Keeps only what `say` received, so an interrupted answer is remembered as far as it got.
    /// An answer to a Calculator sum is held back until buttons were pressed, because the model can also guess it.
    /// Returns false if the model decided that the text was not meant for it. The caller then forgets the turn.
    func reply(to text: String, say: @escaping (String) -> Void, act: (_ tool: String, _ arguments: Any?, _ said: String) -> String) async throws -> Bool {
        add(["role": "user", "content": text])
        let said = try await corrected(text)
        if said != text { lock.withLock { messages[messages.count - 1]["content"] = said } }
        var practiced = false, tries = 0
        var last: String?
        var mustPress = asksForSum(said), reminder: [[String: Any]] = []
        for _ in 0..<5 {
            var heard = "", held = ""
            var mark = SkipMark()
            let pass = { (text: String) in 
                if mustPress { held += text } else if !text.isEmpty, !practiced { heard += text; say(text) }
            }
            var calls: [[String: Any]]
            do {
                calls = try await stream(lock.withLock { messages } + reminder, limit: 400, chance: tries == 0 ? 0 : 0.5) { pass(mark.add($0)) }
                pass(mark.finish())
            } catch let broken as BrokenCall where heard.isEmpty && tries < 3 {
                log("The model wrote a tool call that can't be read, so it tries again: \(broken.text)")
                tries += 1
                continue
            } catch {
                if !heard.isEmpty { add(["role": "assistant", "content": heard + " (interrupted)"]) }
                throw error
            }
            if mark.skipped, !practiced { return false }
            // Nothing ran and nothing was said. The next try gets some chance, or it would write the same again.
            if let call = mark.call { calls = [["function": ["name": call.name, "arguments": call.arguments]]] }
            else if mark.brokenCall { tries += 1; continue }
            if mustPress, !practiced, calls.isEmpty {
                if reminder.isEmpty {
                    log("(no button was pressed for the sum, so it asks the model again)")
                    reminder = [["role": "assistant", "content": held],
                                ["role": "user", "content": "No button was pressed. Call press_buttons for the sum, or ask me one short question if it is not clear."]]
                    continue
                }
                heard = held.contains("?") ? held : Self.noPress
                say(heard)
            }
            if practiced, calls.isEmpty { heard = PracticeControl.spoken; say(heard) }
            // Small models sometimes write nothing after an action, and the user then doesn't know if it happened.
            if calls.isEmpty, heard.isEmpty, let last { heard = Self.spoken(last); say(heard) }
            var answer: [String: Any] = ["role": "assistant", "content": heard]
            if !calls.isEmpty { answer["tool_calls"] = calls }
            add(answer)
            if calls.isEmpty { return true }
            for call in calls {
                let function = call["function"] as? [String: Any]
                let name = function?["name"] as? String ?? ""
                let result = Task.isCancelled ? "stopped before it ran"
                    : act(name, function?["arguments"], said)
                last = result
                if name == "press_buttons" { mustPress = false; reminder = [] }
                if result.hasPrefix(PracticeControl.mark) { practiced = true }
                add(["role": "tool", "tool_name": name, "content": result])
                if let text = Permission.sentence(in: result) {
                    say(text)
                    add(["role": "assistant", "content": text])
                    return true
                }
            }
            try Task.checkCancellation()
        }
        say(practiced ? PracticeControl.spoken : "Sorry, that didn't work. Please say it again.")
        return true
    }

    static let noPress = "I didn't press anything in Calculator. Please say it again."

    static func spoken(_ result: String) -> String {
        ["error", "refused", "stopped"].contains { result.hasPrefix($0) } ? "Sorry, that didn't work." : "Done."
    }

    private func add(_ message: [String: Any]) { lock.withLock { messages.append(message) } }

    private func stream(_ messages: [[String: Any]], limit: Int, tools useTools: Bool = true, chance: Double = 0, token: (String) -> Void) async throws -> [[String: Any]] {
        var request = URLRequest(url: base.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "messages": messages, "stream": true, "think": false, "keep_alive": Self.stays,
            "tools": useTools ? tools.map { ["type": "function", "function": $0] } : [],
            // Without chance, because small models then write far fewer broken tool calls.
            "options": ["num_ctx": 8192, "num_predict": limit, "temperature": chance],
        ] as [String: Any])
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        var calls: [[String: Any]] = []
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let json = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if json["done"] as? Bool == true { mark("model: \(json.filter { $0.key.contains("eval") || $0.key.contains("duration") })") }
            if let error = json["error"] as? String {
                if error.contains("tool") { throw BrokenCall(text: error) }
                throw Problem("Ollama: \(error)")
            }
            if json["done"] as? Bool == true {
                Usage.record("model", mode: mode, model: model, session: session, [
                    "input_tokens": json["prompt_eval_count"] as? Int ?? 0,
                    "output_tokens": json["eval_count"] as? Int ?? 0,
                    "model_ms": (json["total_duration"] as? Int ?? 0) / 1_000_000,
                ])
                let all = json["prompt_eval_count"] as? Int ?? 0, cached = json["prompt_eval_cached_count"] as? Int ?? 0
                meter?.record(provider: model.hasSuffix("cloud") ? "ollama" : "local", model: model, session: session, counting: "change",
                              units: ["input_text": all - cached, "cached_text": cached, "output_text": json["eval_count"] as? Int ?? 0].filter { $0.value > 0 }) { _ in }
            }
            guard let message = json["message"] as? [String: Any] else { continue }
            if let text = message["content"] as? String, !text.isEmpty { token(text) }
            calls += message["tool_calls"] as? [[String: Any]] ?? []
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem("Ollama returned \(http.statusCode).") }
        return calls
    }
}

/// Ollama could not read the tool call that the model wrote. Nothing ran.
private struct BrokenCall: Error, CustomStringConvertible {
    let text: String
    var description: String { "Ollama: \(text)" }
}

/// The button names in a tool call. Models sometimes send the symbol in place of the name.
func buttonNames(_ arguments: Any?) -> [String] {
    let symbols = ["zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
                   "plus": "Add", "minus": "Subtract", "times": "Multiply", "divided by": "Divide", "equals": "Equals", "+": "Add", "-": "Subtract", "\u{2212}": "Subtract", "x": "Multiply", "*": "Multiply", "\u{D7}": "Multiply",
                   "/": "Divide", "\u{F7}": "Divide", "=": "Equals", ".": "Point", "c": "Clear", "ac": "Clear"]
    return (toolArguments(arguments)["names"] as? [Any] ?? []).flatMap { item -> [String] in
        let name = "\(item)"
        if let known = symbols[name.lowercased()] { return [known] }
        // "12.5" is four buttons.
        guard Double(name) != nil, name.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return [name] }
        return name.map { $0 == "." ? "Point" : String($0) }
    }
}

/// Models send the arguments as an object or as JSON text.
func toolArguments(_ arguments: Any?) -> [String: Any] {
    if let object = arguments as? [String: Any] { return object }
    guard let text = arguments as? String else { return [:] }
    return (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
}

/// Cuts streamed text into pieces to speak. The first piece ends at any pause, so sound starts early.
struct Clauses {
    private var pending = ""
    private var first = true

    mutating func add(_ text: String) -> [String] {
        var out: [String] = []
        for c in text {
            pending.append(c)
            // A mark ends a piece only when a space follows, so "3.5" stays whole.
            guard c == " " || c == "\n", let mark = pending.dropLast().last else { continue }
            let ends = first ? ".!?;:," : ".!?;:"
            if ends.contains(mark), pending.count >= (first ? 4 : 12) { out.append(take()) }
        }
        return out
    }

    mutating func finish() -> String? {
        let last = take()
        return last.isEmpty ? nil : last
    }

    private mutating func take() -> String {
        defer { pending = ""; first = false }
        return pending.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
