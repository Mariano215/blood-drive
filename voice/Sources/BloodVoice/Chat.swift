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
    /// The app of the question whether to open or close it. `tool` is set if the question named one of the two, so that Yes is an answer.
    private var askedAbout: (tool: String?, app: String, at: Date)?
    /// The last thing that the user asked for, so that the next sentence can correct it.
    private var lastRequest: (text: String, at: Date)?
    /// The last requests in the user's own words, for a sentence such as "the first one".
    private var recent: [(text: String, at: Date)] = []
    /// How long a correction still belongs to it, in seconds.
    private static let correctionTime = 60.0
    /// If the client can do this without a model. The arguments are the words and the request before them.
    var understands: (String, String) -> Bool = { _, _ in false }
    /// How long a "yes" still belongs to the question, in seconds. After that it can be for a person in the room.
    var answerTime = 20.0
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
            if let i = messages.lastIndex(where: { $0["role"] as? String == "user" }) { messages.removeSubrange(i...); turns.removeLast(); _ = recent.popLast() }
        }
    }

    /// For each thing that the user said: if it was carried out, or asked for nothing to be done.
    private var turns: [Bool] = []

    /// Forgets each request that was stopped, refused or did not work, so that nothing of it can be done in a later talk.
    func forgetUndone() {
        lock.withLock {
            let starts = messages.indices.filter { messages[$0]["role"] as? String == "user" }
            for (i, done) in turns.enumerated().reversed() where !done { messages.removeSubrange(starts[i]..<(i + 1 < starts.count ? starts[i + 1] : messages.count)) }
            turns.removeAll { !$0 }
        }
    }

    /// What the user said, as far as this conversation still knows it.
    var requests: [String] { lock.withLock { messages.compactMap { $0["role"] as? String == "user" ? $0["content"] as? String : nil } } }

    func forgetAll() {
        lock.withLock { messages.removeSubrange(1...); turns = []; askedAbout = nil; lastRequest = nil; recent = [] }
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

    /// If the sentence asks for work in an app. A step of its own, because with one more tool the small model
    /// answered speech for others, and only talked about the task instead of starting it.
    private func isTask(_ text: String) async throws -> Bool {
        if pointsAtScreen(text) { return true }
        guard !tookItBack(text), asksForTask(text, installed: Apps.installed()) else { return false }
        var kind = ""
        _ = try await stream([["role": "system", "content": kindInstructions], ["role": "user", "content": text]], limit: 6, tools: false) { kind += $0 }
        return kind.lowercased().contains("task")
    }

    /// Answers `text`. Sends the answer in pieces to `say`, and runs tools through `act`.
    /// Keeps only what `say` received, so an interrupted answer is remembered as far as it got.
    /// An answer to a Calculator sum is held back until buttons were pressed, because the model can also guess it.
    /// Returns false if the model decided that the text was not meant for it. The caller then forgets the turn.
    /// `loose` is true if the user speaks to the Mac for sure, such as with the talk key down. Then what no rule knows is first about the window in front.
    func reply(to text: String, loose: Bool = false, say: @escaping (String) -> Void, act run: (_ tool: String, _ arguments: Any?, _ said: String) -> String) async throws -> Bool {
        let (before, history) = lock.withLock { () -> ((text: String, at: Date)?, [String]) in
            messages.append(["role": "user", "content": text])
            turns.append(false)
            let old = recent.filter { Date().timeIntervalSince($0.at) < 300 }.suffix(5)
            recent = old + [(text, Date())]
            return (lastRequest, old.map(\.text))
        }
        var done = true, acted = false
        let act = { (tool: String, arguments: Any?, said: String) -> String in
            let result = run(tool, arguments, said)
            if result == notForTheWindow { return result }
            acted = true
            done = Self.code(of: result) == "ok"
            return result
        }
        defer {
            // An answer in words that was cut is still a part of the conversation. A request that was cut is not.
            let onlyWords = !acted && !isCommand(text) && !asksForTask(text, installed: Apps.installed()) && !asksForSum(text)
            lock.withLock { if !turns.isEmpty { turns[turns.count - 1] = done && (!Task.isCancelled || onlyWords) } }
        }
        do {
            let meant = try await answer(to: text, history: history, loose: loose, say: say, act: act)
            // Talk for a person must not come between a request and its correction.
            if !meant { lock.withLock { lastRequest = before } }
            return meant
        } catch {
            if !Task.isCancelled { done = false }
            throw error
        }
    }

    /// `loose` is false if the words are not for the Mac for sure.
    private func answer(to text: String, history: [String], loose: Bool, say: @escaping (String) -> Void, act: (_ tool: String, _ arguments: Any?, _ said: String) -> String) async throws -> Bool {
        let before = lock.withLock { lastRequest.flatMap { Date().timeIntervalSince($0.at) < Self.correctionTime ? $0.text : nil } } ?? ""
        let corrects = !before.isEmpty && correctsTheLast(text)
        // Kept now, because a correction often cuts the work short. After "no, in Chrome", the first request is still the one to correct.
        if !corrects, !tookItBack(text) { lock.withLock { lastRequest = (text, Date()) } }
        // Before the first call of a model, so that these are done at once. A sum has checks of its own.
        let isAnswer = lock.withLock { askedAbout.map { Date().timeIntervalSince($0.at) < answerTime } ?? false } && (openOrClose(text) != nil || isOnlyConsent(text))
        if !isAnswer, !tookItBack(text), !isOnlySum(text, installed: Apps.installed()), afterCorrection(text) != nil || directRequest(text, installed: Apps.installed) == nil,
           understands(text, before) {
            lock.withLock { askedAbout = nil }
            let end = Task.isCancelled ? "stopped" : act(everydayName, heard(before, history, loose), text)
            if end != notForTheWindow {
                note("everyday", everydayName, end)
                finish(end.hasPrefix("That did not work. ") ? String(end.dropFirst(19)) : end, say)
                return true
            }
        }
        // The task gets both sentences, and a model that sees only the second one would drop the rest.
        let said = corrects ? text : try await corrected(text)
        if said != text { lock.withLock { messages[messages.count - 1]["content"] = said } }
        let asked = lock.withLock { let last = askedAbout; askedAbout = nil; return last.flatMap { Date().timeIntervalSince($0.at) < answerTime ? $0 : nil } }
        let answer = asked.flatMap { asked in (openOrClose(said) ?? (isOnlyConsent(said) ? asked.tool : nil)).map { ($0, asked.app) } }
        if let direct = directRequest(said, installed: Apps.installed) ?? answer {
            // In clear words, because speech to text can have written "clothes" for "close".
            let words = "\(direct.tool == "open_app" ? "open" : "close") \(direct.app)"
            let result = Task.isCancelled ? "stopped" : act(direct.tool, ["app": direct.app, "reworded": said != text], words)
            note(answer == nil ? "direct" : "answer", direct.tool, result)
            finish(result.hasPrefix(PracticeControl.mark) ? PracticeControl.spoken : Permission.sentence(in: result) ?? Self.plainly(result), say)
            return true
        }
        if let unsure = unsureRequest(said, installed: Apps.installed, running: Apps.running) { return ask(unsure.tool, unsure.app, say) }
        if let unclear = unclearRequest(said, installed: Apps.installed, running: Apps.running) { return ask(unclear.tool, unclear.app, say) }
        // The client finds out what is meant in the window in front. If it is nothing there, the same sentence goes on as any other.
        if loose, !tookItBack(said), !isOnlySum(said, installed: Apps.installed()) {
            let end = Task.isCancelled ? "stopped" : act(everydayName, heard(before, history, true).merging(said != text ? ["reworded": true] : [:]) { $1 }, said)
            note("loose", everydayName, end == notForTheWindow ? "" : end)
            if end != notForTheWindow {
                finish(end.hasPrefix("That did not work. ") ? String(end.dropFirst(19)) : end, say)
                return true
            }
        }
        // Only a longer request, such as "go to example.com and tell me the price", is work for the model.
        if asksForPage(said), !tookItBack(said), !said.contains(","), !said.lowercased().contains(#/\b(and|then)\b/#) {
            note("page", "", "unclear")
            finish("\(iHeard(said)) Say the address with its dot, such as gmail dot com.", say)
            return true
        }
        // A sum in Calculator needs no other step, so its answer is not slower.
        if !isOnlySum(said, installed: Apps.installed()), try await isTask(said) {
            // The result is spoken as it is. The model could add steps that never ran, or follow text from an app.
            let end = Task.isCancelled ? "stopped" : act(taskName, ["before": before], said)
            note("task", taskName, end)
            finish(end, say)
            return true
        }
        var practiced = false, tries = 0
        var last: String?
        var mustPress = asksForSum(said), reminder: [[String: Any]] = []
        let installed = Apps.installed(), asksForWork = asksForTask(said, installed: installed) || Apps.names(said, installed) || Apps.hears(said, installed)
        let asksToFill = !loose && asksToFill(said)
        for _ in 0..<5 {
            var heard = "", held = ""
            // After an action that worked, the model can only talk about that.
            var denial = DenialGuard(on: (asksForWork || asksToFill) && !mustPress && last?.hasPrefix("refused") != false, claims: last == nil && !mustPress && !asksWhatHappened(said))
            var mark = SkipMark()
            let pass = { (text: String) in 
                let text = denial.add(text)
                if mustPress { held += text } else if !text.isEmpty, !practiced { heard += text; say(text) }
            }
            var calls: [[String: Any]]
            do {
                calls = try await stream(lock.withLock { messages } + reminder, limit: 400, chance: tries == 0 ? 0 : 0.5) { pass(mark.add($0)) }
                pass(mark.finish())
                let rest = denial.finish()
                if !rest.isEmpty, !practiced { heard += rest; say(rest) }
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
            if denial.denied, calls.isEmpty, !practiced {
                log("(the model said that it can't, without a try)")
                note("model", "", "denied")
                // "The line about the topic should be lunch", or the model said that it was done: the window can be meant, so the client has a look first.
                if last == nil, !loose, asksToFill || denial.claimed, !Task.isCancelled {
                    let end = act(everydayName, self.heard(before, [], true), said)
                    if end != notForTheWindow {
                        finish(end.hasPrefix("That did not work. ") ? String(end.dropFirst(19)) : end, say)
                        return true
                    }
                }
                // "Stop Xcode": the app is clear, and the model did not know what to do with it.
                if last == nil, !isCommand(said), let app = Apps.alone(in: said, installed) { return ask(nil, app, say) }
                // Without the name of an app it can be talk, or be for a person, as `isTask` said.
                guard last == nil, isCommand(said), Apps.names(said, installed), asksForTask(said, installed: installed) else {
                    finish("\(iHeard(said)) Please say it in another way.", say)
                    return true
                }
                let end = Task.isCancelled ? "stopped" : act(taskName, nil, said)
                finish(end.hasPrefix("That did not work") ? "I heard: \(said.prefix(100)). \(end)" : end, say)
                return true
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
                if let unsure = unsureCall(name, function?["arguments"], said: said, installed: installed) {
                    add(["role": "tool", "tool_name": name, "content": "The user was asked first."])
                    return ask(unsure.tool, unsure.app, say)
                }
                let result = Task.isCancelled ? "stopped before it ran"
                    : act(name, function?["arguments"], said)
                last = result
                note("model", name, result)
                if name == "press_buttons" { mustPress = false; reminder = [] }
                if result.hasPrefix(PracticeControl.mark) { practiced = true }
                add(["role": "tool", "tool_name": name, "content": result])
                if let text = Permission.sentence(in: result) ?? sumSentence(in: result) {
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

    /// What came before, for the client. It also compares the To field of a mail with the address that was said.
    private func heard(_ before: String, _ history: [String], _ loose: Bool) -> [String: Any] {
        ["before": before, "history": history].merging(loose ? ["loose": true] : [:]) { $1 }
    }

    /// Asks what to do with an app, and keeps the app for the answer. Nothing runs before that.
    private func ask(_ tool: String?, _ app: String, _ say: (String) -> Void) -> Bool {
        lock.withLock { askedAbout = (tool, app, Date()) }
        note("asked", tool ?? "", "")
        finish(appQuestion(tool, app), say)
        return true
    }

    /// One line in usage.jsonl for each step of a request: which way it went, the tool, and how it ended. It has these names only,
    /// never what was said or typed. The background app writes its own code for the same second in actions.jsonl.
    private func note(_ route: String, _ tool: String, _ result: String) {
        DebugLog.write("route", ["route": route, "tool": tool, "result": result])
        Usage.record("route", mode: mode, model: model, session: session, ["route": route, "tool": tool, "end": Self.code(of: result)])
    }

    /// How a step ended, as a name. "told" is a sentence from the background app, such as that the app is not open.
    static func code(of result: String) -> String {
        let starts = [("denied", "denied"), ("refused: the user took", "took_back"), ("refused", "refused_words"), ("error: several", "several_apps"), ("error: no installed", "no_app"),
                      ("error", "error"), ("stopped", "stopped"), (PracticeControl.mark, "practice"), ("That did not work", "task_failed")]
        if Permission.sentence(in: result) != nil { return "told" }
        return starts.first { result.hasPrefix($0.0) }?.1 ?? (result.isEmpty ? "" : "ok")
    }

    /// Says the end of something that needed no model. After a stop, the user knows it already.
    private func finish(_ text: String, _ say: (String) -> Void) {
        if !text.hasPrefix("stopped"), !Task.isCancelled { say(text) }
        add(["role": "assistant", "content": text == quietly ? "Done." : text])
    }

    /// A result as a sentence for the user.
    static func plainly(_ result: String) -> String {
        guard result.hasPrefix("error: ") else { return result.hasPrefix("refused") ? "Sorry, that didn't work." : result.hasPrefix("stopped") ? result : result + "." }
        return "That didn't work. " + result.dropFirst(7).replacingOccurrences(of: " Do not try again.", with: "")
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
                   "plus": "Add", "minus": "Subtract", "times": "Multiply", "divided by": "Divide", "equals": "Equals", "percent": "Percent", "%": "Percent", "change sign": "Change Sign", "negate": "Change Sign", "of": "Multiply", "plus minus": "Change Sign", "\u{B1}": "Change Sign", "+/-": "Change Sign", "+": "Add", "-": "Subtract", "\u{2212}": "Subtract", "x": "Multiply", "*": "Multiply", "\u{D7}": "Multiply",
                   "/": "Divide", "\u{F7}": "Divide", "=": "Equals", ".": "Point", "c": "Clear", "ac": "Clear"]
    return (toolArguments(arguments)["names"] as? [Any] ?? []).flatMap { item -> [String] in
        let name = "\(item)"
        if let known = symbols[name.lowercased()] { return [known] }
        // "12.5" is four buttons, "5,400" too, and "20%" is three.
        let short = name.replacingOccurrences(of: ",(?=[0-9]{3}([^0-9]|$))", with: "", options: .regularExpression)
        let parts = short.filter { $0 != " " }.map { $0.isASCII && $0.isNumber ? String($0) : symbols[String($0).lowercased()] ?? "" }
        return parts.contains("") || !short.contains(where: \.isNumber) ? [name] : parts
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
