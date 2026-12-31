import AppKit

/// A log of what was heard, what came of it and what was said back, to find faults in a test copy. The other half is control/debug.blood.
enum DebugLog {
    /// False in Git. Only the script that builds a test copy turns it on while it builds, and package.sh refuses that for a public name.
    static let on = false
    private static let queue = DispatchQueue(label: "debug.log")
    private nonisolated(unsafe) static var id = ""
    /// One for each sentence. The client gets it too.
    static var talk: String { on ? queue.sync { id } : "" }

    /// Begins a new sentence.
    static func heard(_ text: String, ended: Double) {
        guard on else { return }
        queue.sync { id = String(UUID().uuidString.prefix(8)) }
        write("heard", ["text": text, "after_ms": Int((now() - ended) * 1000), "front": NSWorkspace.shared.frontmostApplication?.localizedName ?? ""])
    }

    static func write(_ what: String, _ more: @autoclosure () -> [String: Any]) {
        // Only the test copy has a folder of its own in its settings.
        guard on, ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"] != nil else { return }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = more().merging(["from": "voice", "what": what, "at": format.string(from: Date()), "talk": talk]) { a, _ in a }
        queue.async {
            guard var data = try? JSONSerialization.data(withJSONObject: line, options: .sortedKeys) else { return }
            data.append(10)
            let fd = open(Settings.supportFolder.appendingPathComponent("debug.jsonl").path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
            guard fd >= 0 else { return }
            _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            close(fd)
        }
    }
}
