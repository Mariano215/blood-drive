import Foundation

/// What the launcher and the voice app tell each other about the permission. Only the launcher can find out, because it starts
/// the check the same way as the background app. Any program can send these messages, so they only change a text, or make the
/// launcher look for itself.
public enum Access {
    static let question = Notification.Name("local.blood-drive.access.question"), answer = Notification.Name("local.blood-drive.access.answer")

    /// Asks the launcher to look now. `refused` says that macOS just refused an app, so the background app may have an old answer.
    public static func ask(refused: Bool = false, in folder: URL = Background.folder) { post(question, refused, folder) }

    /// Calls `heard` with each answer of the launcher, on the main thread.
    public static func listen(in folder: URL = Background.folder, _ heard: @escaping @MainActor (Bool) -> Void) { observe(answer, folder, heard) }

    static func post(_ name: Notification.Name, _ yes: Bool, _ folder: URL) {
        DistributedNotificationCenter.default().postNotificationName(name, object: folder.path, userInfo: ["yes": yes ? "1" : "0"], deliverImmediately: true)
    }

    static func observe(_ name: Notification.Name, _ folder: URL, _ heard: @escaping @MainActor (Bool) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: name, object: folder.path, queue: .main) { note in
            let yes = note.userInfo?["yes"] as? String == "1"
            MainActor.assumeIsolated { heard(yes) }
        }
    }
}

/// Runs the background app. A running program can miss a permission that it got after its start, so while the permission is
/// missing, a new short process looks for it now and then. When it is there, the background app starts again, but
/// never during an action or an open question. With the permission there, nothing looks any more.
///
/// The check is a child of the same program as the background app, so macOS answers both the same way.
@MainActor
public final class Keeper {
    public struct Pace {
        var fast = 3.0, slow = 30.0, fastFor = 600.0, retry = 1.0
        public init() {}
    }

    private let program: URL, folder: URL, pace: Pace
    private let ended: (Int32) -> Void
    private var child: Process?
    private(set) var allowed: Bool?
    private var checking = false, checkAgain = false, asked = false, doubt = false
    private var due = false, replacing = false, stopping = false
    private var since = ProcessInfo.processInfo.systemUptime
    private var next: DispatchWorkItem?
    /// Without this, macOS slows the timers of an app without a window.
    private var awake: NSObjectProtocol?

    /// `ended` gets the exit status of the background app if it ends by itself or after `stop`.
    public init(_ program: URL, in folder: URL = Background.folder, pace: Pace = Pace(), ended: @escaping (Int32) -> Void) {
        self.program = program
        self.folder = folder
        self.pace = pace
        self.ended = ended
    }

    public func start() {
        Access.observe(Access.question, folder) { [weak self] refused in self?.look(refused: refused) }
        run()
        if child != nil { check() }
    }

    public func stop() {
        stopping = true
        next?.cancel()
        if let child, child.isRunning { child.terminate() }
    }

    private func run() {
        let process = Process()
        process.executableURL = program
        process.arguments = ["serve"]
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self.childEnded(status) } }
        }
        do {
            try process.run()
            child = process
        } catch {
            child = nil
            ended(1)
        }
    }

    private func childEnded(_ status: Int32) {
        child = nil
        guard replacing, !stopping else { next?.cancel(); stopping = true; return ended(status) }
        replacing = false
        due = false
        run()
    }

    private func look(refused: Bool) {
        since = ProcessInfo.processInfo.systemUptime
        asked = true
        doubt = doubt || refused
        check()
    }

    private func check() {
        guard !stopping else { return }
        guard !checking else { checkAgain = true; return }
        next?.cancel()
        checking = true
        let process = Process()
        process.executableURL = program
        process.arguments = ["allowed"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let yes = process.terminationReason == .exit && process.terminationStatus == 0
            DispatchQueue.main.async { MainActor.assumeIsolated { self.checked(yes) } }
        }
        do { try process.run() } catch { return checked(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if process.isRunning { process.terminate() } }
    }

    private func checked(_ yes: Bool) {
        checking = false
        guard !stopping else { return }
        if checkAgain { checkAgain = false; return check() }
        if yes, allowed == false || doubt { due = true }
        if asked || allowed != yes { Access.post(Access.answer, yes, folder) }
        allowed = yes
        asked = false
        doubt = false
        if yes {
            awake.map(ProcessInfo.processInfo.endActivity)
            awake = nil
            if due { replace() }
        } else {
            if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for the permission") }
            let slow = ProcessInfo.processInfo.systemUptime - since > pace.fastFor
            again(slow ? pace.slow : pace.fast) { $0.check() }
        }
    }

    private func again(_ seconds: Double, _ what: @escaping @MainActor (Keeper) -> Void) {
        next?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { what(self) } } }
        next = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Ends the background app at a quiet moment. `childEnded` then starts the new one.
    private func replace() {
        guard due, !replacing, !stopping, let child else { return }
        replacing = true
        let pid = child.processIdentifier, folder = folder
        DispatchQueue.global().async {
            // Another copy may serve this folder. That one is not ours to end.
            let quits = Background.server(in: folder) == pid && Background.quitIdle(in: folder)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard !quits, self.child?.processIdentifier == pid else { return }
                self.replacing = false
                self.again(self.pace.retry) { $0.replace() }
            } }
        }
    }
}
