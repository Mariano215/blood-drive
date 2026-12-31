import AppKit
import Packaged
import SwiftUI

/// Connects Claude Code, the Claude app, Codex and Grok Build. The command `blood-drive connect` does all of it and has all the words,
/// see client/connect.blood.
struct ClaudeLink: Sendable {
    enum Program: String, CaseIterable, Sendable { case code = "claude-code", app = "claude-app", codex, grok = "grok-build"
        var name: String {
            switch self {
            case .code: "Claude Code"
            case .app: "The Claude app"
            case .codex: "Codex"
            case .grok: "Grok Build (Cursor)"
            }
        }
    }
    /// `found` is an app that can't say more.
    enum State: String, Sendable { case missing, off, on, other, plugin, found, unknown }

    let client: URL

    /// Changes nothing. It takes about as long as a start of Claude Code, so never wait for it on the main thread.
    func states() -> [Program: State] {
        let process = Process(), output = Pipe()
        process.executableURL = client
        process.arguments = ["connect", "status"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").reduce(into: [:]) { all, line in
            let words = line.split(separator: " ")
            if words.count == 2, let program = Program(rawValue: String(words[0])) { all[program] = State(rawValue: String(words[1])) ?? .unknown }
        }
    }

    /// The command asks its question only in a terminal, so that a person sees it. This is such a terminal, and `agrees` shows the
    /// question. It is not a way around it: nothing here can go on without the notice of the command.
    func connect(_ program: Program, agrees: (String) -> Bool) -> (done: Bool, text: String) {
        var ours: Int32 = -1, theirs: Int32 = -1
        guard openpty(&ours, &theirs, nil, nil, nil) == 0 else { return (false, "macOS gave no terminal.") }
        defer { close(ours) }
        // Another program that starts now must not hold this terminal open.
        _ = fcntl(ours, F_SETFD, FD_CLOEXEC)
        let process = Process(), terminal = FileHandle(fileDescriptor: theirs, closeOnDealloc: false)
        process.executableURL = client
        process.arguments = ["connect", program.rawValue]
        process.standardInput = terminal
        process.standardOutput = terminal
        process.standardError = terminal
        let runs = (try? process.run()) != nil
        close(theirs)
        guard runs else { return (false, "Blood Drive's command did not start.") }
        let end = "Type yes to go on:"
        var said = Data(), asked = false, buffer = [UInt8](repeating: 0, count: 4096)
        var text: String { String(decoding: said, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n") }
        while true {
            let count = read(ours, &buffer, buffer.count)
            guard count > 0 else { break }
            said.append(contentsOf: buffer[..<count])
            guard !asked, let mark = text.range(of: end) else { continue }
            asked = true
            let answer = agrees(text[..<mark.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)) ? "yes\n" : "no\n"
            _ = write(ours, answer, answer.utf8.count)
            said = Data()
        }
        process.waitUntilExit()
        // A terminal repeats what was typed.
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
        return (process.terminationStatus == 0, lines.filter { !["", "yes", "no", end].contains(String($0)) }.joined(separator: "\n"))
    }

    /// Only Claude Code and Codex have a command for this.
    func disconnect(_ program: Program) -> (done: Bool, text: String) {
        let process = Process(), output = Pipe()
        process.executableURL = client
        process.arguments = ["disconnect", program.rawValue]
        process.standardInput = FileHandle.nullDevice
        process.standardError = output
        guard (try? process.run()) != nil else { return (false, "Blood Drive's command did not start.") }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus == 0, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

@MainActor
final class ClaudeModel: ObservableObject {
    @Published var states: [ClaudeLink.Program: ClaudeLink.State]?
    @Published var note = ""
    @Published var failed = false
    @Published var busy = false
    private let link = TaskRunner.findClient().map(ClaudeLink.init)

    func refresh() async {
        guard let link else { states = [:]; return }
        states = await Task.detached { link.states() }.value
    }

    func connect(_ program: ClaudeLink.Program) {
        run { link in link.connect(program) { notice in DispatchQueue.main.sync { MainActor.assumeIsolated { Self.agrees(program, notice) } } } }
    }

    func disconnect(_ program: ClaudeLink.Program) {
        if program != .app { return run { $0.disconnect(program) } }
        let alert = NSAlert()
        alert.messageText = "Remove Blood Drive in the Claude app"
        alert.informativeText = "Only the Claude app can remove it. Open its Settings, choose Extensions, and remove Blood Drive there."
        alert.addButton(withTitle: "Open Claude")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else { return }
        NSWorkspace.shared.open(app)
    }

    private func run(_ work: @escaping @Sendable (ClaudeLink) -> (done: Bool, text: String)) {
        guard let link, !busy else { return }
        busy = true
        note = ""
        Task {
            // Not a job of Swift, because this waits for a person.
            let end = await withCheckedContinuation { next in DispatchQueue.global().async { next.resume(returning: work(link)) } }
            failed = !end.done
            note = end.text
            await refresh()
            busy = false
        }
    }

    static func question(_ program: ClaudeLink.Program, _ notice: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Connect \(program == .app ? "the Claude app" : program.name) to Blood Drive?"
        alert.informativeText = notice
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        // Return must not agree to something that nobody read.
        alert.buttons[0].keyEquivalent = ""
        return alert
    }

    private static func agrees(_ program: ClaudeLink.Program, _ notice: String) -> Bool {
        question(program, notice).runModal() == .alertFirstButtonReturn
    }
}

struct ClaudePage: View {
    @ObservedObject var model: ClaudeModel

    var body: some View {
        Form {
            Section {
                ForEach(ClaudeLink.Program.allCases, id: \.self) { program in
                    LabeledContent(program.name) { row(program, model.states.map { $0[program] ?? .unknown }) }
                }
            } header: {
                Text("Use with an assistant")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !model.note.isEmpty { Text(model.note).foregroundStyle(model.failed ? .red : .primary).textSelection(.enabled) }
                    caption("When it is connected, an assistant can use the apps on this Mac by the names of their buttons. Text from their windows goes to the company behind it. Blood Drive asks you about each app first.")
                    if let states = model.states {
                        if ![.missing, nil].contains(states[.codex]) { caption("Codex shares this with the ChatGPT app.") }
                        // The command says the same right after Connect.
                        if states[.codex] == .on, !model.note.contains("codex -a") { caption("If Codex is set to never ask you, it refuses what Blood Drive would do. Then start it with codex -a on-request, or choose in Codex that it asks you.") }
                        if states[.grok] == .found { caption("Blood Drive can't see if it is in Grok Build. To check or remove it, open Customize in the sidebar there.") }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .task { await model.refresh() }
        // The person was in the Claude app and clicked Install there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.refresh() } }
    }

    @ViewBuilder private func row(_ program: ClaudeLink.Program, _ state: ClaudeLink.State?) -> some View {
        HStack {
            Text(Self.words(state)).foregroundStyle(.secondary)
            switch state {
            case .off: Button("Connect…") { model.connect(program) }.disabled(model.busy)
            case .found: Button("Add…") { model.connect(program) }.disabled(model.busy)
            case .on, .other: Button(program == .app ? "Disconnect…" : "Disconnect") { model.disconnect(program) }.disabled(model.busy)
            default: EmptyView()
            }
        }
    }

    static func words(_ state: ClaudeLink.State?) -> String {
        switch state {
        case nil: "Looking…"
        case .missing: "Not found on this Mac"
        case .off: "Not connected"
        case .on: "Connected"
        case .other: "Connected to another copy"
        case .plugin: "Connected by its plugin"
        case .found: "Found"
        case .unknown: "Could not find out"
        }
    }
}

/// One line in the first window, for a person who has Claude and may not know that it can use Blood Drive. It comes once.
@MainActor
final class ClaudeHint: NSObject {
    static let text = "Claude can use the apps on this Mac through Blood Drive."
    private static let key = "saidThatClaudeCanConnect"
    private let window: NSWindow, store: UserDefaults, open: () -> Void
    private var looked = false
    private(set) var view: NSStackView?

    init(_ window: NSWindow, in store: UserDefaults = .standard, open: @escaping () -> Void) {
        self.window = window
        self.store = store
        self.open = open
    }

    /// Call it when nothing more important waits for the person. It looks once in each run of the app.
    func offer(_ link: ClaudeLink? = TaskRunner.findClient().map(ClaudeLink.init), isSeen: @escaping @MainActor (NSWindow) -> Bool = { $0.isVisible }) async {
        guard !looked, !store.bool(forKey: Self.key), let link else { return }
        looked = true
        let all = await Task.detached { link.states() }.value
        let states = [all[.code], all[.app]].compactMap { $0 }
        // Claude can come later, so without it the line waits.
        guard states.contains(where: { $0 != .missing && $0 != .unknown }), isSeen(window) else { return }
        store.set(true, forKey: Self.key)
        if !states.contains(where: { [.on, .other, .plugin].contains($0) }) { show() }
    }

    private func show() {
        guard let all = window.contentView as? NSStackView else { return }
        let label = NSTextField(wrappingLabelWithString: Self.text)
        label.preferredMaxLayoutWidth = 400
        let view = NSStackView(views: [label, NSStackView(views: [NSButton(title: "No Thanks", target: self, action: #selector(dismiss)), NSButton(title: "Show Me…", target: self, action: #selector(more))])])
        view.orientation = .vertical
        view.alignment = .leading
        all.addArrangedSubview(view)
        self.view = view
        fit()
    }

    @objc private func more() { dismiss(); open() }

    @objc private func dismiss() {
        view?.removeFromSuperview()
        view = nil
        fit()
    }

    private func fit() {
        guard let all = window.contentView else { return }
        let top = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(NSSize(width: 440, height: all.fittingSize.height))
        window.setFrameTopLeftPoint(top)
    }
}
