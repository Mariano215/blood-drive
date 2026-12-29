import Foundation

/// Follows if sound plays now. Silence does not count, because Gemini sends that too.
final class Talking {
    private let lock = NSLock()
    var changed: (Bool) -> Void
    private var waiting = 0
    private var round = 0
    private var held = false
    private var on = false
    private var ended = -Double.infinity

    init(_ changed: @escaping (Bool) -> Void) { self.changed = changed }

    /// Returns what to call when this sound has played.
    func queued(loud: Bool) -> () -> Void {
        guard loud else { return {} }
        let mine = lock.withLock { () -> Int in waiting += 1; update(); return round }
        return { [self] in lock.withLock { if mine == round { waiting -= 1; update() } } }
    }

    /// Seconds since the last sound.
    func quietTime() -> Double { lock.withLock { on ? 0 : now() - ended } }
    func playing(within seconds: Double) -> Bool { lock.withLock { on || now() - ended < seconds } }
    func flushed() { lock.withLock { round += 1; waiting = 0; update() } }
    func hold(_ on: Bool) { lock.withLock { held = on; update() } }

    private func update() {
        let talks = waiting > 0 && !held
        if talks != on {
            on = talks
            ended = now()
            changed(talks)
        }
    }
}

/// The small Fang that points at what Blood Drive uses. He is a separate program, and the voice never waits for him.
final class FangHelper {
    private let process = Process()
    private let pipe = Pipe()
    private var ended = false
    private let queue = DispatchQueue(label: "fang", qos: .utility)

    /// Nil if the program is not there. The voice works without it.
    init?(program: URL? = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("Fang")) {
        guard let program, FileManager.default.isExecutableFile(atPath: program.path) else { return nil }
        process.executableURL = program
        process.standardInput = pipe
        let fd = pipe.fileHandleForWriting.fileDescriptor
        // If Fang crashes, a write fails. It must not end or block this program.
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        do { try process.run() } catch { return nil }
    }

    func talk(_ on: Bool) { tell(on ? "talking" : "quiet") }

    /// He goes away at once.
    func end() {
        queue.async { [self] in
            ended = true
            try? pipe.fileHandleForWriting.close()
        }
    }

    func tell(_ order: String) {
        queue.async { [self] in
            // The last sound can report after the end.
            guard !ended else { return }
            let line = Array("\(order)\n".utf8)
            _ = write(pipe.fileHandleForWriting.fileDescriptor, line, line.count)
        }
    }
}
