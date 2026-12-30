import Foundation
import Security

/// The time between the click on an update and the first good start of the new version. The version from before is
/// kept in a private folder until then, and a watcher that runs from that copy puts it back if the new one does not start.
public struct Trial: Codable, Equatable {
    /// The path of the app that is replaced, and both versions.
    let app: String, from: String, to: String

    static func place(_ folder: URL) -> URL { folder.appendingPathComponent("Previous version") }
    static func copy(_ folder: URL) -> URL { place(folder).appendingPathComponent("Blood Drive.app") }
    private static func file(_ folder: URL) -> URL { place(folder).appendingPathComponent("trial.json") }
    private static func report(_ folder: URL) -> URL { place(folder).appendingPathComponent("started") }
    private static func note(_ folder: URL) -> URL { folder.appendingPathComponent("update-note.txt") }
    /// Beside the app, so that the last step of putting it back is one rename.
    private var staged: URL { URL(fileURLWithPath: app).deletingLastPathComponent().appendingPathComponent(".Blood Drive previous version.app") }

    static func read(_ folder: URL) -> Trial? { (try? Data(contentsOf: file(folder))).flatMap { try? JSONDecoder().decode(Trial.self, from: $0) } }

    /// Copies the app and starts the watcher. On APFS the copy takes almost no time or space.
    public static func begin(_ app: OneApp, to version: String, in folder: URL = Background.folder) throws {
        guard let from = app.version else { throw Trouble("This copy of Blood Drive has no version.") }
        let files = FileManager.default
        end(folder)
        try files.createDirectory(at: place(folder), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try files.copyItem(at: app.url, to: copy(folder))
            guard isWhole(copy(folder)) else { throw Trouble("This copy of Blood Drive is damaged. Get the new version from the web page.") }
            // Last, because it says that the copy is complete.
            try JSONEncoder().encode(Trial(app: app.url.path, from: from, to: version)).write(to: file(folder), options: .atomic)
            try watch(folder)
        } catch {
            end(folder)
            throw error
        }
    }

    /// Forgets the trial and the copy. The watcher sees that and ends.
    public static func end(_ folder: URL = Background.folder) {
        let staged = read(folder)?.staged
        try? FileManager.default.removeItem(at: file(folder))
        try? FileManager.default.removeItem(at: place(folder))
        if let staged { try? FileManager.default.removeItem(at: staged) }
    }

    /// The voice app of the new version works.
    public static func started(_ app: OneApp, in folder: URL = Background.folder) {
        guard let trial = read(folder), app.url.path == trial.app, let version = app.version else { return }
        try? Data(version.utf8).write(to: report(folder), options: .atomic)
    }

    /// Goes on after the Mac stopped halfway. Each start of the app calls this.
    public static func resume(_ app: OneApp, in folder: URL = Background.folder) {
        guard let trial = read(folder), app.url.path == trial.app, let lock = Lock(folder) else { return }
        lock.release()
        // The new version is there but nobody watches it. Or it never came, and then nothing is left to do.
        if app.version == trial.to { try? watch(folder) } else { end(folder) }
    }

    /// What the watcher has to say, once.
    public static func takeNote(in folder: URL = Background.folder) -> String? {
        defer { try? FileManager.default.removeItem(at: note(folder)) }
        return try? String(contentsOf: note(folder), encoding: .utf8)
    }

    /// Starts the watcher from the copy, in a session of its own, so that it goes on when this app ends.
    private static func watch(_ folder: URL) throws {
        guard let program = OneApp(copy(folder))?.launcher.path else { throw Trouble("The copy of Blood Drive is not complete.") }
        var how: posix_spawnattr_t?, files: posix_spawn_file_actions_t?
        posix_spawnattr_init(&how)
        posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&how); posix_spawn_file_actions_destroy(&files) }
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        for fd in Int32(0)...2 { posix_spawn_file_actions_addopen(&files, fd, "/dev/null", O_RDWR, 0) }
        var pid: pid_t = 0
        var words = [program, "watch", folder.path].map { strdup($0) } + [nil]
        defer { words.forEach { free($0) } }
        let code = posix_spawn(&pid, program, &files, &how, &words, environ)
        guard code == 0 else { throw Trouble("The watcher for the update did not start, code \(code).") }
    }

    /// True if the signature is valid, with everything inside.
    static func isWhole(_ app: URL) -> Bool {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess && code.map { SecStaticCodeCheckValidity($0, flags, nil) } == errSecSuccess
    }

    /// Only one watcher at a time. The lock ends with its process.
    struct Lock {
        private let fd: Int32
        init?(_ folder: URL) {
            fd = open(folder.appendingPathComponent(".update.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return nil }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        }
        func release() { close(fd) }
    }

    /// How long the watcher waits, in seconds.
    struct Patience {
        /// For the installer, after the voice app ended.
        var install = 120.0
        /// For the first good start of the new version. After a third of it, the watcher opens the app itself.
        var start = 90.0
    }

    /// The whole work of the watcher. `open` starts an app.
    static func watch(in folder: URL, patience: Patience = Patience(), open: (URL) -> Void) {
        guard let lock = Lock(folder), let trial = read(folder) else { return }
        defer { lock.release() }
        let app = URL(fileURLWithPath: trial.app)
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        // 1. The old version is still there. While its voice app runs, the installer waits for that to end.
        var alone = now()
        while OneApp.version(at: app) != trial.to {
            guard read(folder) == trial else { return }
            if let one = OneApp(app), !Background.running([one.voice]).isEmpty { alone = now() }
            if now() - alone > patience.install {
                end(folder)
                say("Blood Drive could not install version \(trial.to). You still have version \(trial.from).", folder)
                return open(app)
            }
            usleep(100_000)
        }
        // A command in a terminal can start the old background app again just before the change. It would answer for the new one.
        var info = stat()
        if stat(app.path, &info) == 0, let pid = Background.server(in: folder) {
            let changed = Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) / 1e9
            if Background.start(of: pid) < changed { kill(pid, SIGTERM) }
        }
        // 2. The new version is there. Its background app must answer, and its voice app must say that it started.
        let begun = now()
        var opened = false
        while now() - begun < patience.start {
            guard read(folder) == trial else { return }
            if (try? String(contentsOf: report(folder), encoding: .utf8)) == trial.to, Background.answers(in: folder) { return end(folder) }
            if !opened, now() - begun > patience.start / 3 { opened = true; open(app) }
            usleep(200_000)
        }
        // 3. It did not start.
        do {
            try trial.putBack(copy(folder), folder)
            end(folder)
            say("Version \(trial.to) of Blood Drive did not start, so version \(trial.from) is back.", folder)
        } catch {
            // The copy stays, so that nothing is lost.
            say("Version \(trial.to) of Blood Drive did not start, and version \(trial.from) could not be put back: \(error) Get Blood Drive from its web page.", folder)
        }
        open(app)
    }

    private func putBack(_ copy: URL, _ folder: URL) throws {
        guard Self.isWhole(copy), OneApp.version(at: copy) == from else { throw Trouble("The copy of it is damaged.") }
        let app = URL(fileURLWithPath: app), files = FileManager.default
        try? files.removeItem(at: staged)
        try files.copyItem(at: copy, to: staged)
        let kept = OneApp(app).map { [$0.command] } ?? []
        let left = { let spared = Background.running(kept); return Background.running([app]).filter { !spared.contains($0) } }
        left().forEach { kill($0, SIGTERM) }
        if !Background.wait(5, until: { left().isEmpty }) { left().forEach { kill($0, SIGKILL) } }
        // One step: at any moment, a whole app is there.
        let how = files.fileExists(atPath: app.path) ? UInt32(RENAME_SWAP) : 0
        guard renamex_np(staged.path, app.path, how) == 0 else { throw Trouble("\(String(cString: strerror(errno))).") }
    }

    private static func say(_ text: String, _ folder: URL) { try? Data(text.utf8).write(to: note(folder), options: .atomic) }
}
