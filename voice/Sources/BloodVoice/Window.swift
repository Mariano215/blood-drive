import AppKit
import Packaged
import SwiftUI
import UniformTypeIdentifiers

/// Runs the app until it exits. The run loop starts it, and not this job: inside a job, no other work for
/// the main thread ever runs, so a window would show but its buttons would do nothing.
@MainActor
func runApp(_ kept: AnyObject) async {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { MainActor.assumeIsolated { NSApplication.shared.run() } }
    CFRunLoopWakeUp(CFRunLoopGetMain())
    while true {
        try? await Task.sleep(for: .seconds(86400))
        withExtendedLifetime(kept) {}
    }
}

/// The one Settings window of Blood Drive. Each change is saved at once.
@MainActor
enum SettingsWindow {
    static func show(_ page: SettingsPages.Page = .talk) async {
        guard claim() else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = make(SettingsModel(), page: page)
        let closer = Closer()
        window.delegate = closer
        let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu()
        sub.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = sub
        menu.addItem(item)
        app.mainMenu = menu
        bringForward(window)
        // The icon in the menu bar was clicked again.
        DistributedNotificationCenter.default().addObserver(forName: again, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { bringForward(window) }
        }
        await runApp(closer)
    }

    private static let again = Notification.Name("local.blood-drive.voice.settings")

    /// macOS often refuses to make a program active that another one started. Its window then opened behind the
    /// others, and nobody saw it. So the window goes to the front also without that.
    static func bringForward(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApplication.shared.activate()
    }

    static func make(_ model: SettingsModel, page: SettingsPages.Page = .talk) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsPages(model: model, page: page)))
        window.title = "Blood Drive Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        // Before this, the window has no size yet, and its corner would be in the middle of the screen.
        window.layoutIfNeeded()
        window.setContentSize(window.contentViewController!.view.fittingSize)
        window.center()
        return window
    }

    /// Only one window at a time. A second start brings the first one forward.
    private static func claim() -> Bool {
        try? makePrivateFolder(Settings.supportFolder)
        let file = open(Settings.supportFolder.appendingPathComponent(".settings-window.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard file >= 0 else { return true }
        if flock(file, LOCK_EX | LOCK_NB) == 0 {
            return true
        }
        close(file)
        DistributedNotificationCenter.default().postNotificationName(again, object: nil, userInfo: nil, deliverImmediately: true)
        return false
    }

    private final class Closer: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) { NSApplication.shared.terminate(nil) }
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var settings = Settings.load()
    @Published var models: [String] = []
    @Published var note = ""
    /// What happened to the last app or name that the user added. `refresh` leaves it alone, because it runs right after the panel closes.
    @Published var addNote = ""
    @Published var blocked = AppRules.blocked()
    @Published var allowed = AppRules.allowed()
    @Published var added = AppRules.added()
    @Published var builtIn: [AppRules.BuiltIn] = []
    @Published var everyday = Everyday.saved()
    @Published var unblocked = AppRules.unblocked()
    /// If the background app is there and can take an app off the list.
    @Published var canForget = false
    @Published var reports: Reports?
    @Published var reportProblem: String?
    @Published var newer = Updates.available()
    @Published var updateNote = ""
    @Published var checking = false
    @Published var sample = Sample.none
    /// Only the downloaded app needs this. install.sh does it for a source build.
    private let command = OneApp.current.map { TerminalCommand($0) }
    @Published var commandState = OneApp.current.map { TerminalCommand($0).state }
    /// The app that opened this window could not get the talk shortcut.
    @Published var talkKeyTaken = false
    enum Sample { case none, loading, playing }
    private var playing: Task<Void, Never>?
    private var loaded: LocalVoice?
    /// 0 for tests without sound.
    var volume: Float = 1

    func refresh() async {
        settings = Settings.load()
        talkKeyTaken = TalkKeyTaken.isTaken(settings.talkShortcut)
        newer = Updates.available()
        blocked = AppRules.blocked()
        allowed = AppRules.allowed()
        added = AppRules.added()
        unblocked = AppRules.unblocked()
        everyday = Everyday.saved()
        if builtIn.isEmpty { builtIn = await Task.detached { AppRules.builtIn() }.value }
        canForget = await Task.detached { (try? Reports.features(LineSocket(path: Settings.socket)).contains("apps")) ?? false }.value
        do {
            models = try await Chat.models()
            note = ""
        } catch { note = "Ollama is not running, so the list of AI models is not complete." }
    }

    func set(_ name: String, _ value: String) {
        do {
            try Settings.save(name, value)
            try settings.set(name, value)
            if name == "keep-records" { Usage.tidy() }
            if name == "talk-shortcut" {
                talkKeyTaken = false
                // The app sees the change in the file and tries the new keys.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    talkKeyTaken = TalkKeyTaken.isTaken(settings.talkShortcut)
                }
            }
        } catch { note = "\(error)" }
    }

    func checkUpdates() async {
        checking = true
        let answered = await Updates.check()
        newer = Updates.available()
        updateNote = answered ? newer == nil ? "You have the newest version" : "" : "Couldn't check"
        checking = false
    }

    func getUpdate() {
        guard OneApp.current != nil, ProcessInfo.processInfo.environment[Updates.asks] != nil else { NSWorkspace.shared.open(Updates.page); return }
        print(Updates.request)
    }

    func choice(_ name: String, _ value: @escaping (Settings) -> String) -> Binding<String> {
        Binding(get: { value(self.settings) }, set: { self.set(name, $0) })
    }

    func block(_ apps: [String]) {
        do { try AppRules.setBlocked(apps); blocked = apps } catch { note = "\(error)" }
    }

    static func allows(_ app: AppRules.BuiltIn) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Allow Blood Drive to use \(app.name)?"
        alert.informativeText = "It is blocked because it can hold passwords, money, settings or commands. The AI model can make mistakes, and text on the screen can mislead it. Blood Drive still asks before risky actions, but it does not see every risk."
        alert.addButton(withTitle: "Keep Blocked")
        alert.addButton(withTitle: "Allow")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// To allow one of these is a choice with a warning. To block it again is not.
    func setUnblocked(_ app: AppRules.BuiltIn, _ on: Bool) {
        if on, !Self.allows(app) { return }
        do {
            try AppRules.setUnblocked(app.id, on)
            unblocked = AppRules.unblocked()
        } catch { note = "\(error)" }
    }

    func loadReports() async {
        do {
            reports = try await Task.detached { try Reports.load() }.value
            reportProblem = nil
        } catch { reportProblem = "\(error)" }
    }

    /// Only the background app writes the list of allowed apps.
    func forget(_ app: String) {
        Task {
            do {
                try await Task.detached {
                    let reply = try LineSocket(path: Settings.socket).ask(["id": 1, "op": "forget", "app": app])
                    guard reply["ok"] as? Bool == true else {
                        throw Problem("The app was not removed: \((reply["error"] as? [String: Any])?["message"] ?? "no details")")
                    }
                }.value
                allowed = AppRules.allowed()
            } catch { note = "\(error)" }
        }
    }

    /// Only the app that opened this window can do it.
    @Published var hasOld = OldInstall.found != nil && ProcessInfo.processInfo.environment[Updates.asks] != nil

    func replaceOld() {
        guard OldOffer.confirm() else { return }
        print(OldOffer.request)
        // It takes a few seconds.
        Task {
            for _ in 0..<60 where hasOld {
                try? await Task.sleep(for: .milliseconds(500))
                hasOld = OldInstall.found != nil
            }
        }
    }

    /// Changes files only after a click on the question that names them.
    func setUpCommand() {
        guard let command else { return }
        let alert = NSAlert()
        alert.messageText = "Set up the blood-drive command?"
        alert.informativeText = command.plan
        alert.addButton(withTitle: "Set Up")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try command.setUp() } catch { note = "\(error)" }
        commandState = command.state
    }

    func chooseBlocked() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Block"
        // Read again after the panel closes, because another part of the app may have changed the file.
        guard panel.runModal() == .OK, let old = AppRules.blocked() else { return }
        block(old + panel.urls.map(AppRules.id(of:)).filter { !old.contains($0) })
    }

    /// The user picks the app, so this is their Yes for it.
    func chooseAdded() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Allow"
        panel.message = "Which app may Blood Drive use for you?"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        add(url)
    }

    /// Adds the picked app, or says why not. `allows` asks about an app that is blocked from the start.
    func add(_ picked: URL, allows: (AppRules.BuiltIn) -> Bool = SettingsModel.allows) {
        // The place without links, as macOS names it for a running app. Safari in /Applications is a link.
        let url = AppRules.real(picked), app = AppRules.Added(path: url.path, bundleID: Bundle(url: url)?.bundleIdentifier ?? "")
        // Read again after the panel closes, because another part of the app may have changed the file.
        let others = AppRules.added()
        added = others
        if others.contains(where: { $0.path == app.path }) { addNote = "\(app.name) is in the list already."; return }
        if let problem = AppRules.problem(adding: app, to: others, blocked: AppRules.blocked() ?? [], installed: Apps.paths()) { addNote = problem; return }
        if builtIn.isEmpty { builtIn = AppRules.builtIn() }
        if let closed = builtIn.first(where: { $0.id.lowercased() == app.bundleID.lowercased() }), !unblocked.contains(where: { $0.lowercased() == closed.id.lowercased() }) {
            guard allows(closed) else { addNote = "\(app.name) was not added, because it is still blocked."; return }
            do { try AppRules.setUnblocked(closed.id, true); unblocked = AppRules.unblocked() } catch { addNote = "\(error)"; return }
        }
        saveAdded(others + [app])
    }

    /// The same window as at the first start. An app that loses its mark asks again, also if it had a Yes of its own.
    func chooseEveryday() {
        let known = Everyday.known(), before = Set(known.filter { Everyday.isAllowed($0) }.map(\.path))
        guard let chosen = EverydayWindow.ask(known, marked: before, first: false) else { return }
        do {
            try Everyday.save(chosen)
            for app in known where before.contains(app.path) && !chosen.contains(app) {
                if AppRules.added().contains(where: { $0.path == app.path }) { saveAdded(AppRules.added().filter { $0.path != app.path }) }
                if canForget { forget(app.bundleID) }
            }
            everyday = Everyday.saved()
        } catch { note = "\(error)" }
    }

    func rename(_ app: AppRules.Added, _ names: [String]) {
        let all = AppRules.added()
        for name in names { if let problem = AppRules.problem(name: name, for: app, added: all, installed: Apps.installed()) { addNote = problem; return } }
        saveAdded(all.map { $0.path == app.path ? AppRules.Added(path: $0.path, bundleID: $0.bundleID, names: names) : $0 })
    }

    /// Also takes back an earlier Yes for it, so that Blood Drive asks again.
    func removeAdded(_ app: AppRules.Added) {
        saveAdded(AppRules.added().filter { $0.path != app.path })
        if canForget { forget(app.bundleID) }
    }

    private func saveAdded(_ apps: [AppRules.Added]) {
        do { try AppRules.setAdded(apps); added = apps; addNote = "" } catch { addNote = "\(error)" }
    }

    func playSample() {
        if let playing { return playing.cancel() }
        let settings = settings
        sample = .loading
        playing = Task {
            do {
                var ready = loaded?.changed(to: settings.localVoice, speed: settings.localSpeed)
                if ready == nil { ready = try await LocalVoice.load(settings.localVoice, speed: settings.localSpeed) }
                guard let voice = ready else { return }
                loaded = voice
                let audio = LiveAudio(speed: settings.localVoice == VoiceChoice.all[0].id ? settings.localSpeed : 1)
                try Task.checkCancellation()
                try audio.startSpeaker(volume: volume)
                defer { audio.stop() }
                sample = .playing
                try await Task.detached {
                    try await voice.speak("Hi, I'm Blood Drive. This is how I sound.") { audio.play($0); return true }
                }.value
                await withTaskCancellationHandler { await audio.finish() } onCancel: { audio.flush() }
            } catch is CancellationError {
            } catch { note = "The sample could not play: \(error)" }
            sample = .none
            playing = nil
        }
    }
}

struct SettingsPages: View {
    enum Page: String, CaseIterable { case talk = "Talk", safety = "Safety and Privacy", reports = "Reports", assistants = "Assistants", updates = "Updates" }
    let model: SettingsModel
    @State var page: Page
    @StateObject var claude = ClaudeModel()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding([.top, .horizontal], 20)
            switch page {
            case .talk: SettingsView(model: model)
            case .safety: SafetyPage(model: model)
            case .reports: ReportsPage(model: model)
            case .assistants: ClaudePage(model: claude)
            case .updates: UpdatesPage(model: model)
            }
        }
        .task { await model.refresh() }
        // Another part of the app may have changed the file, such as the Fang switch in the menu bar.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.refresh() } }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            UpdateNotice(model: model)
            if model.hasOld {
                Section {
                    LabeledContent("The Blood Drive that you built yourself is still here") { Button("Replace…") { model.replaceOld() } }
                }
            }
            Section {
                Picker("Talk with", selection: model.choice("mode") { $0.mode.rawValue }) {
                    Text("Voice on this Mac").tag("local")
                    Text("Gemini voice").tag("gemini")
                    Text("Text only").tag("text")
                }
                if model.settings.mode != .gemini {
                    let elsewhere = model.settings.llmProvider != "ollama"
                    Picker("AI model", selection: Binding(get: { elsewhere ? "" : model.settings.llm }, set: {
                        guard !$0.isEmpty else { return }
                        model.set("llm", $0)
                        model.set("llm-provider", "ollama")
                    })) {
                        if elsewhere { Text("\(model.settings.llm) (\(model.settings.llmProvider))").tag("") }
                        ForEach(Set(model.models + (elsewhere ? [] : [model.settings.llm])).sorted(), id: \.self) {
                            Text($0 == Settings().llm ? "\($0) (recommended)" : $0).tag($0)
                        }
                    }
                }
            } footer: {
                switch model.settings.mode {
                case .local: caption("Free. What you say stays on this Mac.")
                case .gemini: caption("About $0.09 a minute, also in silence, plus thinking. Google hears what you say.")
                case .text: caption("You type and it types. Free, and it stays on this Mac.")
                }
            }
            if model.settings.mode != .text { TalkShortcutSection(model: model) }
            if model.settings.mode == .local {
                Section {
                    Picker("Voice", selection: model.choice("voice") { $0.localVoice }) {
                        ForEach(groups, id: \.self) { group in
                            Section(group) {
                                ForEach(VoiceChoice.all.filter { $0.group == group }, id: \.self) { Text($0.name).tag($0.id) }
                            }
                        }
                        if !VoiceChoice.all.contains(where: { $0.id == model.settings.localVoice }) {
                            Text(model.settings.localVoice).tag(model.settings.localVoice)
                        }
                    }
                    LabeledContent("Speed") {
                        HStack {
                            Slider(value: Binding(get: { model.settings.localSpeed },
                                                  set: { model.set("speed", String(format: "%.1f", $0)) }),
                                   in: Settings.speeds, step: 0.1) { Text("Speed") }
                                .labelsHidden()
                            Text(String(format: "%.1fx", model.settings.localSpeed)).monospacedDigit().frame(width: 36)
                        }
                    }
                    HStack {
                        Button(model.sample == .none ? "Play sample" : "Stop") { model.playSample() }
                        if model.sample == .loading { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    caption("Alba starts to talk soonest. The style of a voice is part of the voice, so try a few.")
                }
            } else if model.settings.mode == .gemini {
                Section {
                    LabeledContent("Voice", value: model.settings.geminiVoice)
                } footer: {
                    caption("Google does not list other voices, accents or speeds for this Gemini model.")
                }
            }
            Section {
                Toggle("Show Fang", isOn: Binding(get: { model.settings.fang }, set: { model.set("fang", $0 ? "on" : "off") }))
            } footer: {
                caption("A small bat-winged drop that points at what Blood Drive uses.")
            }
            Section {
                Toggle("Microphone sounds", isOn: Binding(get: { model.settings.micSounds }, set: { model.set("mic-sounds", $0 ? "on" : "off") }))
            } footer: {
                caption("One heartbeat when it starts to listen, and another when the microphone goes off.")
            }
            if let state = model.commandState {
                Section {
                    LabeledContent("Command in Terminal") {
                        switch state {
                        case .missing: Button("Set Up…") { model.setUpCommand() }
                        case .ready: Text("blood-drive")
                        case .taken: Text("Another file has this name")
                        }
                    }
                } footer: {
                    caption(state == .ready ? "Open a new Terminal window to use it." : "With it you can also control your apps by typing. You don't need it to talk.")
                }
            }
            Section {} footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !model.note.isEmpty { Text(model.note).foregroundStyle(.red) }
                    caption("Changes are saved at once. Voice and AI changes start with your next conversation.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        // On a small screen it scrolls.
        .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 900) - 100)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var groups: [String] {
        VoiceChoice.all.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

private struct TalkShortcutSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let key = model.settings.talkShortcut
        Section {
            Toggle("Talk shortcut", isOn: Binding(get: { key != nil }, set: { model.set("talk-shortcut", $0 ? Settings.standardTalk.text : "off") }))
            if key != nil { LabeledContent("Keys") { ShortcutButton(model: model, name: "talk-shortcut") } }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let key, key == model.settings.stopShortcut { Text("\(key.symbols) already stops everything, so it starts no talk.").foregroundStyle(.red) }
                else if let key, model.talkKeyTaken { Text("Another app uses \(key.symbols). Choose other keys.").foregroundStyle(.red) }
                caption("Press it once to start and once to stop. Or hold it while you talk, and let go.")
            }
        }
    }
}

/// Nothing, unless there is a newer version.
private struct UpdateNotice: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let newer = model.newer {
            Section { LabeledContent("Version \(newer) is available") { Button(Updates.button) { model.getUpdate() } } }
        }
    }
}

struct UpdatesPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            UpdateNotice(model: model)
            Section {
                Toggle("Check for updates once a day", isOn: Binding(get: { model.settings.checkUpdates }, set: { model.set("check-updates", $0 ? "on" : "off") }))
                LabeledContent(model.updateNote.isEmpty ? Updates.current.map { "This is version \($0)" } ?? "This build has no version" : model.updateNote) {
                    Button("Check now") { Task { await model.checkUpdates() } }.disabled(model.checking)
                }
            } footer: {
                if !model.note.isEmpty { Text(model.note).foregroundStyle(.red) }
                caption("This contacts GitHub and sends nothing about how you use Blood Drive. GitHub sees your internet address, as with any visit.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
