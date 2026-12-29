import Foundation

/// The blood-drive command in Terminal: a link to the one in the app, and a line that tells Terminal where the link is.
/// install.sh makes the same two. Nothing changes before `setUp`.
public struct TerminalCommand {
    public enum State: Equatable { case missing, ready, taken }
    private let app: OneApp, home: URL, zsh: Bool
    private static let start = "# >>> Blood Drive >>>", end = "# <<< Blood Drive <<<"

    public init(_ app: OneApp, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                shell: String = getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "") {
        self.app = app
        self.home = home
        zsh = shell.hasSuffix("/zsh")
    }

    private var link: URL { home.appendingPathComponent(".local/bin/blood-drive") }
    private var settings: URL { home.appendingPathComponent(".zshrc") }
    private var target: String? { try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) }

    /// `taken` if something else has the name. A link that leads nowhere may go.
    public var state: State {
        if let target {
            if target == app.command.path { return needsLine ? .missing : .ready }
            return FileManager.default.fileExists(atPath: link.path) ? .taken : .missing
        }
        return FileManager.default.fileExists(atPath: link.path) ? .taken : .missing
    }

    /// Only a guess, because a shell can build its path in many ways. One line too many does no harm.
    private var needsLine: Bool {
        guard zsh else { return false }
        return ![".zshrc", ".zprofile", ".zshenv"].contains { name in
            (try? String(contentsOf: home.appendingPathComponent(name), encoding: .utf8))?.contains(".local/bin") ?? false
        }
    }

    /// What a click will change, for the question before it.
    public var plan: String {
        "It makes the link ~/.local/bin/blood-drive to the command in this app."
            + (needsLine ? " It also adds a line to ~/.zshrc, so that Terminal finds the link." : "")
            + (zsh ? "" : " Your shell is not zsh, so add ~/.local/bin to its path yourself.")
    }

    public func setUp() throws {
        if let problem = app.misplaced { throw Trouble(problem) }
        guard state != .taken else { throw Trouble("~/.local/bin/blood-drive is another file, so it stays.") }
        let files = FileManager.default, addsLine = needsLine
        if target != app.command.path {
            try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if target != nil { try files.removeItem(at: link) }
            try files.createSymbolicLink(at: link, withDestinationURL: app.command)
        }
        guard addsLine else { return }
        // Adds to the end and writes nothing else, so a link to this file and its rights stay.
        let fd = open(settings.path, O_RDWR | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw Trouble("Could not change ~/.zshrc. The link is there.") }
        defer { close(fd) }
        var last: UInt8 = 10
        let size = lseek(fd, 0, SEEK_END)
        if size > 0 { pread(fd, &last, 1, size - 1) }
        let text = Array(((last == 10 ? "" : "\n") + "\(Self.start)\nexport PATH=\"$HOME/.local/bin:$PATH\"\n\(Self.end)\n").utf8)
        guard write(fd, text, text.count) == text.count else { throw Trouble("Could not change ~/.zshrc. The link is there.") }
    }
}
