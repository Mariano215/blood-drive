import Foundation

/// The cost meter in the Blood Drive background app. It can refuse a cloud session at the user's limit.
final class Meter {
    private let socket: LineSocket
    private let queue = DispatchQueue(label: "meter")
    private var id = 0

    /// Nil if the background app is not running.
    init?(path: String) {
        guard let socket = try? LineSocket(path: path) else { return nil }
        self.socket = socket
    }

    /// Throws at the limit, or if this version of the app has no meter.
    func allow(model: String) throws {
        let reply = try ask("allow", ["provider": "google", "model": model])
        if reply["ok"] as? Bool == true {
            if let warning = (reply["meter"] as? [String: Any])?["warning"] { log("Cost: \(warning)") }
            return
        }
        let error = reply["error"] as? [String: Any]
        throw Problem("Gemini was not started: \(error?["message"] ?? "the cost meter refused")")
    }

    /// `end` gets the reason if a paid session must end: the limit is reached, or its cost can no longer be counted.
    func record(provider: String = "google", model: String, session: String, counting: String, units: [String: Int],
                result: String = "ok", end: @escaping (String) -> Void) {
        queue.async { [self] in
            let list = units.sorted { $0.key < $1.key }.map { ["kind": $0.key, "count": $0.value] as [String: Any] }
            do {
                let reply = try ask("record", ["provider": provider, "model": model, "purpose": "voice", "session": session,
                                               "counting": counting, "units": list, "result": result])
                guard reply["ok"] as? Bool == true else { return end("the cost was not recorded: \(reply["error"] ?? "no details")") }
                if (reply["meter"] as? [String: Any])?["limit"] as? String == "reached" { end("the spending limit is reached") }
            } catch { end("the cost was not recorded: \(error)") }
        }
    }

    private func ask(_ op: String, _ call: [String: Any]) throws -> [String: Any] {
        id += 1
        return try socket.ask(["id": id, "op": op, "call": call])
    }

    /// The meter's names for what Gemini reports.
    static func units(_ usage: [String: Any]) -> [String: Int] {
        var units: [String: Int] = [:]
        for (theirs, ours) in [("total_audio_seconds", "audio_seconds"), ("total_audio_video_seconds", "audio_video_seconds")] {
            if let n = (usage[theirs] as? NSNumber)?.doubleValue { units[ours] = Int(n.rounded(.up)) }
        }
        // Gemini counts cached tokens inside the input, and thinking apart from the output.
        let tokens = { (name: String) in (usage[name] as? NSNumber)?.intValue ?? 0 }
        let cached = tokens("total_cached_tokens")
        let thinking = ["input_text": tokens("total_input_tokens") - cached, "cached_text": cached,
                        "output_text": tokens("total_output_tokens") + tokens("total_thought_tokens")]
        for (name, count) in thinking where count > 0 { units[name] = count }
        return units
    }
}

/// One JSON object per line in usage.jsonl, for a later display of cost and speed.
/// `counting` is "change" when a line covers one turn, and "total" when it covers the session so far,
/// so totals must not be added together. It holds numbers and model names, never what anybody said.
enum Usage {
    static var file = Settings.supportFolder.appendingPathComponent("usage.jsonl")
    private static let queue = DispatchQueue(label: "usage")
    private static var tidied = Date.distantPast

    /// The app and the Settings window can both change the file.
    private static func locked(_ body: () -> Void) {
        try? makePrivateFolder(file.deletingLastPathComponent())
        let lock = open(file.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        body()
        if lock >= 0 { close(lock) }
    }

    /// Applies the user's choice to the records that are there. A damaged choice deletes nothing.
    static func tidy(_ keep: Settings.KeepRecords? = Settings.recordRule()) {
        queue.sync {
            tidied = Date()
            guard let keep, keep != .forever, FileManager.default.fileExists(atPath: file.path) else { return }
            locked { if keep == .off { try? FileManager.default.removeItem(at: file) } else { prune() } }
        }
    }

    /// Drops lines older than 30 days. A line without a time stays out too, because nobody can say how old it is.
    static func prune(_ now: Date = Date()) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let first = ISO8601DateFormatter().string(from: now.addingTimeInterval(-30 * 86400))
        let lines = text.split(separator: "\n")
        let kept = lines.filter { line in
            let at = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["at"] as? String
            return at.map { $0 >= first } ?? false
        }
        guard kept.count < lines.count else { return }
        try? Data(kept.map { $0 + "\n" }.joined().utf8).write(to: file, options: .atomic)
    }

    static func record(_ kind: String, mode: Settings.Mode, model: String, session: String, counting: String = "change", _ numbers: [String: Any]) {
        guard let keep = Settings.recordRule() else { return }
        if keep == .off || Date().timeIntervalSince(queue.sync { tidied }) > 3600 { tidy(keep) }
        guard keep != .off else { return }
        var line = numbers
        line["at"] = ISO8601DateFormatter().string(from: Date())
        line["kind"] = kind
        line["mode"] = mode.rawValue
        line["model"] = model
        line["session"] = session
        line["counting"] = counting
        queue.sync {
            guard var data = try? JSONSerialization.data(withJSONObject: line, options: .sortedKeys) else { return }
            data.append(10)
            locked { if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else { try? data.write(to: file) } }
        }
    }
}
