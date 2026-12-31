import Foundation
import Security

/// Gemini Live over one WebSocket. It bills for each minute that it is connected, also in silence,
/// so it closes after a minute in which nobody talks.
final class GeminiEngine: Engine {
    /// A stand-in server on this Mac, for tests without a key or a cost.
    static let testServer = ProcessInfo.processInfo.environment["BLOOD_VOICE_TEST_SERVER"]
    private static let host = (testServer.map { "://127.0.0.1:" + $0 } ?? "s://generativelanguage.googleapis.com") + "/v1beta/interactions"
    /// 100 ms, the size that Google recommends.
    private static let chunk = micRate / 10
    private static let idleLimit = 60.0
    /// At most about $0.90 of audio in one session.
    private static let longest = 600.0

    private let settings: Settings
    private let speaker: Speaker
    private let control: Control
    private let key: String
    private let meter: Meter?
    private var ear: Ear!
    var onEnd: (String?) -> Void = { _ in }
    private var id = ""
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private let queue = DispatchQueue(label: "gemini", qos: .userInteractive)
    private let toolQueue = DispatchQueue(label: "gemini.tools")

    // Used on queue only.
    private var outgoing: [Float] = []
    private var userTalks = false
    private var turn = 0
    /// After an instant cut, the rest of the old answer still arrives. It is dropped until a quiet gap.
    private var dropping = false
    private var quiet = 0
    private var lastActivity = Date()
    private var closed = false
    /// The turn that asked for the last task.
    private var taskTurn: Int?
    private var working = false
    private var opened = now()
    private var ended: Double?
    private var reconnect = false
    /// What the user said since they last started to talk.
    private var said = ""
    private var transcripts: [String: (source: String, text: String)] = [:]

    init(_ settings: Settings, speaker: Speaker, control: Control, key: String, meter: Meter?) {
        self.meter = meter
        self.settings = settings
        self.speaker = speaker
        self.control = control
        self.key = key
    }

    /// Reads the key from the login Keychain. It is never printed or written to a file.
    static func readKey() throws -> String {
        if testServer != nil { return "test" }
        var item: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword, kSecAttrService: "blood-drive-gemini", kSecReturnData: true,
        ] as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
        else { throw Problem("No Gemini key in the Keychain under blood-drive-gemini (status \(status)).") }
        return key
    }

    func start() async throws {
        guard let meter else {
            throw Problem("Gemini needs the Blood Drive app, because the app keeps your daily limit. Start it with: open -g -n \"build/Blood Drive.app\" --args serve")
        }
        try meter.allow(model: settings.geminiModel)
        ear = try await Ear.load(turns: false)
        deaf.ended = { [unowned self] in onNotice("") }
        devicesChanged()
        ear.started = { [unowned self] in interrupt() }
        ear.paused = { [unowned self] _ in userTalks = false; ended = now() }
        let functions = allTools.map { $0.merging(["type": "function"]) { a, _ in a } }
        var request = URLRequest(url: URL(string: "http" + Self.host)!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": settings.geminiModel, "store": false, "system_instruction": instructions(for: .gemini), "tools": functions,
            "generation_config": [
                "thinking_level": "low",
                "speech_config": [["voice": settings.geminiVoice, "language": "en-US"]],
                "audio_config": ["input_stream": "audio/pcm;rate=16000"],
            ] as [String: Any],
        ] as [String: Any])
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let id = json?["id"] as? String else {
            let error = (json?["error"] as? [String: Any])?["message"] ?? "no details"
            throw Problem("Gemini refused the session: \(error)")
        }
        self.id = id
        control.session = id
        queue.sync { opened = now(); lastActivity = Date() }
        try await connect()
    }

    private func connect() async throws {
        var request = URLRequest(url: URL(string: "ws" + Self.host + "/live")!)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.maximumMessageSize = 16 << 20
        socket.resume()
        try await socket.send(.string(jsonText(["event_type": "interaction.connect", "id": id])))
        queue.sync { self.socket = socket; reconnect = false }
        receiver = Task { [weak self] in
            while let self {
                do {
                    let message = try await socket.receive()
                    let data = switch message {
                    case .string(let text): Data(text.utf8)
                    case .data(let data): data
                    @unknown default: Data()
                    }
                    if let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        queue.async { self.handle(event) }
                    }
                } catch {
                    let (again, done) = queue.sync { (self.reconnect, self.closed) }
                    if again && !done {
                        do { try await self.connect() } catch { log("Gemini did not reconnect: \(error)"); self.onEnd(nil) }
                    } else if !done {
                        log("Gemini closed the connection: code \(socket.closeCode.rawValue), \(error.localizedDescription)")
                        self.onEnd(nil)
                    }
                    return
                }
            }
        }
    }

    private var finishing = false
    private var silence: DispatchSourceTimer?
    /// Google can decide that nobody talked to it. Then no answer comes, and each minute costs money.
    private static let answerTime = 8.0

    /// Google finds the end of a sentence by itself, so it goes on to hear silence, as from a quiet room.
    func finishHearing() {
        queue.async { [self] in
            finishing = true
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.listen([Float](repeating: 0, count: Self.chunk)) }
            timer.resume()
            silence = timer
        }
    }

    var isBusy: Bool { queue.sync { !closed && (userTalks || working || ended.map { now() - $0 < Self.answerTime } ?? false) } || control.isAsking }

    func hear(_ samples: [Float]) {
        let samples = deaf.pass(samples, speaker)
        queue.async { [self] in if !finishing { listen(samples) } }
    }

    private func listen(_ samples: [Float]) {
        queue.async { [self] in
            guard !closed else { return }
            ear.hear(samples)
            // A task can take longer than a minute without a word.
            if userTalks || working { lastActivity = Date() }
            if Date().timeIntervalSince(lastActivity) > Self.idleLimit {
                log("Nobody talked for a minute, so the Gemini session is closed.")
                finish()
                return
            }
            if now() - opened > Self.longest {
                log("The Gemini session reached 10 minutes, so it is closed.")
                finish()
                return
            }
            outgoing += samples
            while outgoing.count >= Self.chunk {
                let pcm = outgoing.prefix(Self.chunk).map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
                outgoing.removeFirst(Self.chunk)
                let data = pcm.withUnsafeBytes { Data($0) }
                send(["event_type": "input.audio.append", "data": data.base64EncodedString()])
            }
        }
    }

    private let deaf = DeafWhileTalking()
    func devicesChanged() { if deaf.follow(speaker) { onNotice(DeafWhileTalking.notice(settings)) } }
    var onNotice: (String) -> Void = { _ in }
    var onHeard: (String) -> Void = { _ in }
    /// The last sound began while Gemini talked, so it can be the echo.
    private var maybeEcho = false
    private var answers = ""

    private func interrupt() {
        userTalks = true
        maybeEcho = speaker.playing(within: 0.5)
        said = ""
        turn += 1
        // Gemini does not cancel a running action when it is interrupted, so this Mac does.
        control.stop()
        if settings.geminiInterrupt == .instant {
            speaker.flush()
            dropping = true
            quiet = 0
        }
    }

    private func handle(_ event: [String: Any]) {
        switch event["event_type"] as? String {
        case "output.audio.append":
            guard let text = event["data"] as? String, let data = Data(base64Encoded: text) else { return }
            var sound = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 } }
            let loud = sound.contains { abs($0) > 0.01 }
            if loud { lastActivity = Date() }
            if loud, !dropping, !userTalks, let start = ended {
                ended = nil
                Usage.record("answer", mode: .gemini, model: settings.geminiModel, session: id, ["response_ms": Int((now() - start) * 1000)])
            }
            if dropping {
                quiet = loud ? 0 : quiet + sound.count
                if quiet < speakerRate / 5 { return }
                dropping = false
                sound = []
            }
            speaker.play(sound)
        case "output.audio.start":
            if !userTalks { dropping = false }
        case "output.transcript.start":
            if let id = event["transcript_id"] as? String { transcripts[id] = (event["source"] as? String ?? "model", "") }
        case "output.transcript.delta":
            guard let id = event["transcript_id"] as? String, let text = event["text"] as? String else { return }
            if transcripts[id]?.source == "user" {
                said += " " + text
                // The words of the request itself can still arrive after the task started.
                if !withoutFiller(text).isEmpty, turn != taskTurn, !(control.isAsking && isOnlyConsent(text)) { control.stopAll() }
            }
            if event["transcription_type"] as? String != "interim" { transcripts[id]?.text += text }
        case "output.transcript.stop":
            if let id = event["transcript_id"] as? String, let t = transcripts.removeValue(forKey: id), !t.text.isEmpty {
                log("\(t.source == "user" ? "You" : "Gemini"): \(t.text)")
                if t.source == "user" { onHeard(t.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                if t.source != "user" { answers = String((answers + " " + t.text).suffix(2000)) }
                // Google decides what it hears, so its own voice must not get there again.
                else if maybeEcho, Echo.matches(t.text, answers + " " + transcripts.values.filter { $0.source != "user" }.map(\.text).joined(separator: " ")), deaf.start() {
                    log(DeafWhileTalking.notice(settings))
                    onNotice(DeafWhileTalking.notice(settings))
                }
            }
        case "function_call": act(event)
        case "interaction.status_update", "interaction.completed", "interaction.cancelled":
            // Duplex reports the total so far, about every 15 seconds. This is what Google bills.
            if let usage = event["usage"] as? [String: Any] { report(usage, "total") }
        case "usage_update":
            // Gemini Live 1 reports each turn by itself.
            if let usage = event["usage"] as? [String: Any] { report(usage, "change") }
        case "interaction.requires_reconnection": reconnect = true
        case "error": log("Gemini error: \(event["error"] ?? "no details")")
        default: break
        }
    }

    private func act(_ event: [String: Any]) {
        guard let call = event["call_id"], let name = event["name"] as? String else { return }
        let mine = turn
        // A call that arrives while the user talks was decided before the interruption.
        let stale = userTalks
        toolQueue.async { [self] in
            // The user's words can arrive a little after the call.
            let giveUp = now() + 1
            let asked = { [self] in queue.sync {
                asksFor(name, said)
            } }
            while !stale, now() < giveUp, !asked() { usleep(20_000) }
            let (current, words) = queue.sync { () -> (Bool, String) in
                if name == taskName, turn == mine { taskTurn = mine; working = true }
                return (turn == mine, said)
            }
            let result = stale || !current ? "stopped before it ran"
                : runTool(name, event["arguments"], said: words, control: control)
            queue.async { [self] in
                if name == taskName { working = false; lastActivity = Date() }
                send(["event_type": "function_result", "call_id": call, "name": name,
                      "is_error": result.hasPrefix("error"), "result": ["output": result]])
            }
        }
    }

    private func report(_ usage: [String: Any], _ counting: String) {
        Usage.record("provider", mode: .gemini, model: settings.geminiModel, session: id, counting: counting, ["reported": usage])
        meter?.record(model: settings.geminiModel, session: id, counting: counting, units: Meter.units(usage)) { [weak self] reason in
            guard let self else { return }
            queue.async {
                if !self.closed { log("The Gemini session is closed: \(reason).") }
                self.finish()
            }
        }
    }

    private func send(_ event: [String: Any]) {
        socket?.send(.string(jsonText(event))) { _ in }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        silence?.cancel()
        onEnd(nil)
        guard !id.isEmpty else { return }
        Usage.record("session", mode: .gemini, model: settings.geminiModel, session: id, counting: "total",
                     ["session_seconds": Int(now() - opened)])
        send(["event_type": "interaction.cancel"])
        // The last total arrives in this second. Closing the connection also ends the bill if the message is lost.
        queue.asyncAfter(deadline: .now() + 1) { [socket] in socket?.cancel(with: .normalClosure, reason: nil) }
    }

    func close() async {
        queue.sync { control.stopAll(); finish() }
        try? await Task.sleep(for: .milliseconds(1200))
    }
}

private func jsonText(_ object: [String: Any]) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
}
