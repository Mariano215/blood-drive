import Foundation

/// The background app, through its private socket, and the programs that run from a folder.
public enum Background {
    /// The private folder. BLOOD_DRIVE_DIR replaces it, for tests.
    public static let folder = ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Blood Drive")

    public static func answers(in folder: URL = folder) -> Bool { send("ping", in: folder) }

    /// Ends the background app, and what else runs from `places`, except from `spared`. Waits until all of it is gone.
    /// An app spares its command, because an assistant such as Claude keeps it running and would lose its tools.
    public static func quit(_ places: [URL], sparing spared: [URL] = [], in folder: URL = folder, patience: Double = 10) throws {
        _ = send("quit", in: folder)
        func left() -> [pid_t] {
            let kept = running(spared)
            return running(places).filter { !kept.contains($0) && $0 != getpid() }
        }
        // It ends by itself after "quit". What is left then never heard it.
        if !wait(patience / 2, until: { left().isEmpty }) {
            left().forEach { kill($0, SIGTERM) }
            guard wait(patience / 2, until: { left().isEmpty }) else { throw Trouble("Blood Drive did not quit.") }
        }
        guard !answers(in: folder) else { throw Trouble("Another copy of Blood Drive runs from a different folder. Quit that one first.") }
    }

    /// Ends the background app and the launcher of this app, and waits until both are gone. Its command line client stays, because
    /// an assistant such as Claude uses it and starts the background app again when it needs it. Nothing of another copy ends.
    /// `anyway` is asked if a task runs or waits there. False if the person said no.
    public static func quit(_ app: OneApp, in folder: URL = folder, patience: Double = 10, anyway: () -> Bool) throws -> Bool {
        let parts = [app.launcher, app.background]
        if let pid = server(in: folder), running([app.background]).contains(pid), !quitIdle(in: folder) {
            guard anyway() else { return false }
            _ = send("quit", in: folder)
        }
        if !wait(patience / 2, until: { running(parts).isEmpty }) {
            running(parts).forEach { kill($0, SIGTERM) }
            guard wait(patience / 2, until: { running(parts).isEmpty }) else { throw Trouble("A part of Blood Drive did not end. Try again, or restart the Mac.") }
        }
        return true
    }

    /// The processes that run from these folders or files.
    static func running(_ places: [URL]) -> [pid_t] {
        var all = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
        // In a line of its own: `all.prefix` with this call inside it would read the list from before the call.
        let count = proc_listallpids(&all, Int32(all.count * MemoryLayout<pid_t>.size))
        all = Array(all.prefix(Int(max(0, count))))
        let starts = places.map(real)
        return all.filter { pid in
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard pid > 0, proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
            let program = String(cString: path)
            return starts.contains { program == $0 || program.hasPrefix($0 + "/") }
        }
    }

    /// When a process started, in seconds since 1970.
    static func start(of pid: pid_t) -> Double {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return .infinity }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6
    }

    /// The path that macOS gives for a process, such as /private/tmp for /tmp.
    private static func real(_ url: URL) -> String {
        guard let found = realpath(url.path, nil) else { return url.path }
        defer { free(found) }
        return String(cString: found)
    }

    static func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
        // This clock stands still while the Mac sleeps.
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while !done() {
            if ProcessInfo.processInfo.systemUptime > end { return false }
            usleep(50_000)
        }
        return true
    }

    /// The process that answers, or nil.
    static func server(in folder: URL) -> pid_t? {
        guard let fd = connect(folder) else { return nil }
        defer { close(fd) }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 && pid > 0 ? pid : nil
    }

    /// Ends the background app if nothing runs or waits there. False if it goes on.
    static func quitIdle(in folder: URL) -> Bool { reply("quit_idle", in: folder)?.contains("\"ok\":true") ?? false }

    /// Sends one request. True if there was an answer.
    private static func send(_ op: String, in folder: URL) -> Bool { reply(op, in: folder) != nil }

    /// The start of the answer, which is short for these requests.
    private static func reply(_ op: String, in folder: URL) -> String? {
        guard let fd = connect(folder) else { return nil }
        defer { close(fd) }
        let line = Array("{\"id\":1,\"op\":\"\(op)\"}\n".utf8)
        var bytes = [UInt8](repeating: 0, count: 4096)
        guard write(fd, line, line.count) == line.count else { return nil }
        let count = read(fd, &bytes, bytes.count)
        return count > 0 ? String(decoding: bytes[..<count], as: UTF8.self) : nil
    }

    private static func connect(_ folder: URL) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_un(), on: Int32 = 1, limit = timeval(tv_sec: 2, tv_usec: 0)
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(folder.appendingPathComponent("control.sock").path.utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { close(fd); return nil }
        return fd
    }
}
