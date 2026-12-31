import AppKit
import AVFoundation
import Packaged
import Updating

/// The voice as an app: one icon in the menu bar. The microphone is on only between Start and Stop,
/// and the icon shows it. The same code runs `BloodVoice` in a terminal, where the talk starts at once.
@MainActor
final class VoiceApp: NSObject, NSMenuDelegate, NSApplicationDelegate {
    /// `answering` is the rest of a talk whose microphone is off already.
    enum State { case off, starting, on, answering
        var key: TalkKey.Talk { switch self { case .off: .off; case .starting: .starting; case .on: .on; case .answering: .answering } }
    }
    private(set) var state = State.off { didSet { show() } }
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let startStop = NSMenuItem(title: "", action: #selector(flip), keyEquivalent: "")
    private let note = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let inTerminal: Settings?
    private let hotKey = HotKey()
    private var work: Task<Void, Never>?
    private var audio: LiveAudio?
    private var engine: Engine?
    private var control: Control?
    private let fangItem = NSMenuItem(title: "Show Fang", action: #selector(flipFang), keyEquivalent: "")
    private var fang: FangHelper?
    /// Counts the sessions, so that a late message from an old one can't end the new one.
    private var session = 0
    private var closing: Task<Void, Never>?

    /// `terminal` has the settings for one run from a terminal. An app reads the file at each start.
    static func run(terminal: Settings? = nil) async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let voice = VoiceApp(terminal)
        // Old records must go also in weeks without a talk.
        Usage.tidy()
        let hourly = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Usage.tidy()
            MainActor.assumeIsolated { voice.checkUpdates() }
        }
        hourly.tolerance = 600
        if terminal != nil {
            voice.start()
        } else {
            app.delegate = voice
            voice.prepare(model: false)
            voice.checkUpdates()
            voice.watchSettings()
        }
        await runApp(voice)
    }

    private init(_ terminal: Settings?) {
        inTerminal = terminal
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        startStop.target = self
        note.isEnabled = false
        menu.addItem(note)
        menu.addItem(startStop)
        menu.addItem(.separator())
        fangItem.target = self
        menu.addItem(fangItem)
        for (title, action) in [("Settings…", #selector(openSettings)), ("Reports…", #selector(openReports)), ("Quit \(FrontWindow.name)", #selector(quit))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        item.menu = menu
        hotKey.pressed = { [weak self] key in
            guard let self else { return }
            guard key == .talk else { return stop() }
            keyIsDown = true
            (engine as? LocalEngine)?.holdKey(true)
            // Google decides when a talk with Gemini has an end, so there only the window answers.
            let mine = control?.isAsking == true && engine is LocalEngine
            act(talkKey.down(at: now(), state.key, question: mine ? .mine : control?.isAsking == true || QuestionWindow.isOpen ? .other : .none))
        }
        hotKey.released = { [weak self] key in
            guard let self, key == .talk else { return }
            keyIsDown = false
            (engine as? LocalEngine)?.holdKey(false)
            act(talkKey.up(at: now(), state.key))
        }
        Marks.shared.changed = { [weak self] marks in DispatchQueue.main.async { MainActor.assumeIsolated { self?.numbers.show(marks) } } }
        show()
    }

    private let numbers = NumbersOverlay()

    /// Opening the app always shows this window. The notch or a setting of macOS can hide the icon, and then
    /// nobody could see that the app runs, or start a talk.
    private lazy var front = FrontWindow(self, startStop: #selector(flip), settings: #selector(openSettings), update: #selector(getUpdate), replace: #selector(replaceOld), keep: #selector(keepOld))

    func applicationDidFinishLaunching(_ notification: Notification) {
        openFront()
        guard let app = OneApp.current else { return offerClaude() }
        // The watcher of an update waits for this. See Trial.swift.
        Trial.started(app)
        if let note = Trial.takeNote() { tell(note, title: "The update was not installed") }
        if let misplaced = app.misplaced { return tell(misplaced, title: "Blood Drive is not in Applications") }
        Access.listen { [weak self] allowed in
            // One question at a time: first what happens to the old one.
            if let self, !self.offersOld {
                self.permission?.change { $0.heard(allowed: allowed) }
                if allowed { self.offerClaude() }
            }
        }
        Access.ask()
    }

    private lazy var claude = ClaudeHint(front.window) { [weak self] in self?.open(["claude"]) }
    /// Once, when macOS already lets Blood Drive work: which everyday apps it may use. The line about Claude comes after it.
    private func offerClaude() {
        // From the run loop, because an open question would hold up everything else that waits in the main queue.
        RunLoop.main.perform { MainActor.assumeIsolated {
            guard !Everyday.asks else { return }
            if self.state == .off { Everyday.offer() }
            Task { await self.claude.offer() }
        } }
    }

    /// Only the downloaded app has it. The launcher says when the permission is there.
    private lazy var permission = OneApp.current.map { app in
        PermissionWindow(app.url) { [weak self] in
            Task {
                do {
                    let gone = try await Task.detached {
                        try Background.quit(app) { DispatchQueue.main.sync { MainActor.assumeIsolated { Self.quitsAnyway("Restart") } } }
                    }.value
                    guard gone else { return }
                } catch { self?.tell("\(error)", title: "Blood Drive did not restart") }
                await Self.serve(app)
            }
        }
    }

    /// Starts the launcher and the background app of this app, without a second voice app.
    private static func serve(_ app: OneApp) async {
        let how = NSWorkspace.OpenConfiguration()
        how.arguments = ["serve"]
        how.activates = false
        how.createsNewApplicationInstance = true
        _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: how)
    }

    private func control(_ settings: Settings) -> Control {
        let control = makeControl(settings)
        if talkShortcut != nil, settings.mode == .local { (control as? SocketControl)?.question = questionByVoice }
        if inTerminal == nil, permission != nil, let real = control as? SocketControl {
            real.refused = { [weak self] app in DispatchQueue.main.async { MainActor.assumeIsolated {
                // As long as the old one does the work, a permission for the new one changes nothing.
                if self?.offersOld == true, OldInstall.found?.isRunning == true { self?.openFront(); return }
                self?.permission?.change { $0.refused(app) }
                Access.ask(refused: true)
            } } }
            real.blocked = { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.open(["safety"]) } } }
            real.worked = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.permission?.change { $0.worked() } } } }
        }
        return control
    }

    /// Takes the place of what install.sh put on this Mac. Both together only confuse, so the first window offers it until the
    /// person decides, and Settings as long as the old one is there.
    @objc private func replaceOld() { if OldOffer.confirm() { replaceNow() } }

    private var replacing = false
    private var offersOld: Bool { OldInstall.found != nil && !OldInstall.isKept() }

    private func replaceNow() {
        guard let app = OneApp.current, let old = OldInstall.found, !replacing else { return show() }
        guard state == .off else { return tell("Stop talking first. Then click Replace again.", title: "The old Blood Drive was not replaced") }
        replacing = true
        Task {
            do { try await Task.detached { try old.replace(with: app) }.value } catch { tell("\(error)", title: "The old Blood Drive was not replaced") }
            // The one inside this app ended at once if the old one ran.
            await Self.serve(app)
            replacing = false
            show()
            Access.ask()
        }
    }

    @objc private func keepOld() {
        OldInstall.keep()
        show()
        Access.ask()
    }

    /// The user opened the app while it already ran.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openFront()
        permission?.change { $0.reopen() }
        if OneApp.current != nil { Access.ask() }
        return false
    }

    private func openFront() {
        show()
        SettingsWindow.bringForward(front.window)
    }

    /// Not during a talk, because the menu then says that nothing leaves this Mac. Nothing waits for the answer.
    nonisolated static func mayCheck(_ state: State, _ settings: Settings) -> Bool { state == .off && settings.checkUpdates && Updates.isDue() }

    private func checkUpdates() {
        guard inTerminal == nil, Self.mayCheck(state, Settings.load()) else { return }
        Task {
            _ = await Updates.check()
            show()
        }
    }

    /// Only the downloaded app can update itself. With a source build, the person gets the new code from the web page.
    private lazy var oneClick = OneApp.current.map { app in OneClick(app) { [weak self] in self?.tell($0, title: "Blood Drive was not updated") } }

    @objc private func getUpdate() {
        guard let oneClick else { NSWorkspace.shared.open(Updates.page); return }
        guard state == .off else { return tell("Stop talking first. Then click \(Updates.button) again.", title: "Blood Drive was not updated") }
        oneClick.install()
    }

    func menuWillOpen(_ menu: NSMenu) {
        show()
        prepare(model: true)
        prepareAudio()
    }

    /// Loads what a talk needs before the click, so that the microphone starts soon after it. The microphone stays off.
    /// The AI model takes much more memory, so it waits until the menu opens.
    private func prepare(model: Bool) {
        let settings = inTerminal ?? Settings.load()
        guard state == .off, settings.mode == .local else { return }
        Task { _ = try? await LocalModels.shared.load(settings) }
        if model { Task { await Chat.load(settings.llm) } }
    }

    private let kept = KeptSound(microphoneRuns: { LiveAudio.microphoneRuns }) { LiveAudio(speed: $0) }
    private var soundWatch: SoundWatch?
    private static var mayListen: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Keeps the sound set up for the talk shortcut, with the microphone off. A talk in a terminal has no such key.
    private func keepSound() {
        guard inTerminal == nil else { return }
        if soundWatch == nil { soundWatch = SoundWatch(kept) }
        let settings = Settings.load()
        kept.keep(talkShortcut != nil && settings.mode != .text && Self.mayListen ? LocalVoice.speakerSpeed(settings) : nil)
    }

    /// Sets up the sound while the menu is open, which takes macOS about a second. The microphone stays off.
    private func prepareAudio() {
        let settings = inTerminal ?? Settings.load()
        guard state == .off, settings.mode != .text, Self.mayListen else { return }
        kept.menuOpened(LocalVoice.speakerSpeed(settings))
    }

    /// What the menu says in each state, apart from the drawing so that a test can read it.
    /// `key` is the talk shortcut, if it works now, and `hint` is what the user should know about the last press of it.
    nonisolated static func words(_ state: State, _ settings: Settings, loading: Bool = false, key: Shortcut? = nil, hint: String? = nil) -> (note: String, button: String, canPress: Bool) {
        let place = settings.mode == .gemini ? "Google hears you" : "nothing leaves this Mac"
        return switch state {
        case .off where settings.mode == .text: ("Text only is chosen in Settings", "Start Talking", false)
        case .off: ("Microphone is off" + (hint.map { ". \($0)" } ?? ""), "Start Talking" + (key.map { "  \($0.symbols)" } ?? ""), true)
        case .starting: ("Not listening yet, please wait…", "Cancel", true)
        case .on where loading: ("Microphone is on, but the AI model is still loading…", "Stop Talking  \(settings.stopShortcut.symbols)", true)
        case .on: ("Microphone is on, \(place)", "Stop Talking  \(settings.stopShortcut.symbols)", true)
        case .answering: ("Not listening, it answers", "Stop  \(settings.stopShortcut.symbols)", true)
        }
    }

    private var used: Settings?
    /// Why this talk goes on in another way.
    private var notice: String?

    /// The talk is on, but no sound arrives from the microphone.
    private var deafened = false
    /// The first answer waits for the AI model.
    private var loading = false

    private func show() {
        let state = self.state == .on && deafened ? State.starting : hearsAnswer ? .on : self.state
        let words = Self.words(state, used ?? inTerminal ?? Settings.load(), loading: loading, key: talkShortcut, hint: hint)
        note.title = notice == nil || state == .answering ? words.note : "\(words.note), but off while it talks (echo)"
        note.toolTip = notice
        startStop.title = words.button
        startStop.isEnabled = words.canPress
        if inTerminal == nil { front.show(note.title, words.button, words.canPress, listens: self.state == .on || hearsAnswer, update: Updates.available(), old: offersOld) }
        let image = NSImage(systemSymbolName: state == .on ? "mic.fill" : state == .starting ? "hourglass" : state == .answering ? "ellipsis.bubble.fill" : "drop.fill",
                            accessibilityDescription: "Blood Drive: \(words.note)")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = state == .on ? .systemRed : nil
        item.button?.toolTip = "Blood Drive: \(words.note)"
        fangItem.state = !fangOff && Settings.load().fang ? .on : .off
    }

    /// Fang was turned off, but the choice could not be saved. It works until the app ends.
    private var fangOff = false

    @objc private func flipFang() {
        let on = fangItem.state == .off
        do {
            try Settings.write("fang", on)
            fangOff = false
        } catch {
            fangOff = !on
            tell("\(error)", title: "Your choice for Fang was not saved")
        }
        fang?.tell(fangOff ? "off" : "on")
        show()
    }

    private var talkKey = TalkKey()
    private var keyIsDown = false
    /// The microphone is on again for the answer to a question.
    private var hearsAnswer = false
    /// The talk shortcut that works now.
    private var talkShortcut: Shortcut?
    private var wantedShortcut: Shortcut?
    private var hint: String?
    /// The Settings window waits for new keys, so this app must not take them.
    private var choosesKeys = false
    private var settingsWatch: DispatchSourceFileSystemObject?

    /// The Settings window is another program, and people can also change the file.
    private func watchSettings() {
        try? makePrivateFolder(Settings.supportFolder)
        let folder = Darwin.open(Settings.supportFolder.path, O_EVTONLY | O_CLOEXEC)
        if folder >= 0 {
            // The folder and not the file, because each change puts a new file in its place.
            let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
            watch.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.takeTalkKey(); self?.keepSound() } }
            watch.setCancelHandler { close(folder) }
            watch.resume()
            settingsWatch = watch
        }
        takeTalkKey()
        keepSound()
    }

    private func takeTalkKey() {
        guard inTerminal == nil else { return }
        let wanted = choosesKeys ? nil : Settings.load().talkKey
        guard wanted != wantedShortcut else { return }
        wantedShortcut = wanted
        // The old key never goes up for this app any more.
        keyIsDown = false
        (engine as? LocalEngine)?.holdKey(false)
        act(talkKey.up(at: now(), state.key))
        hotKey.unregister(.talk)
        talkShortcut = nil
        hint = nil
        if let wanted {
            do { try hotKey.register(wanted, as: .talk); talkShortcut = wanted } catch { log("\(error)"); hint = "Another app uses \(wanted.symbols)." }
        }
        TalkKeyTaken.save(wanted != nil && talkShortcut == nil ? wanted : nil)
        show()
    }

    private func act(_ action: TalkKey.Action) {
        switch action {
        case .nothing: break
        case .start: start(withKey: true)
        case .stop: stop()
        case .tooShort:
            stop()
            hint = Settings.load().micSounds ? "Hold the key until the heartbeat." : "Hold the key until the icon is red."
        case .finish: finishHearing()
        case .again:
            // Also after a cut, so that a "yes" over the question still belongs to it. What was stopped is forgotten, see `Chat.forgetUndone`.
            keepTalk()
            finish()
            start(withKey: true)
        case .fresh:
            last.forget()
            (engine as? LocalEngine)?.startFresh()
        case .hearAnswer: hearAnswer()
        case .endAnswer:
            audio?.endAnswer()
            engine?.finishHearing()
            endAnswer()
        }
    }

    /// The user holds the key over a question of their own request, after the microphone went off.
    private func hearAnswer() {
        guard state == .answering, let audio, let engine = engine as? LocalEngine else { return }
        let mine = session
        audio.expectAnswer()
        engine.hearAnswer()
        Task {
            do {
                // Off the main thread, because it takes macOS a moment, and the key can go up before that.
                let isOn = try await Task.detached { try audio.hearAnswer { engine.hear($0) } }.value
                guard isOn, session == mine, keyIsDown else { return }
                hearsAnswer = true
                show()
                if Settings.load().micSounds { audio.playChime() }
            } catch { log("The microphone did not start for the answer, so please click it: \(error)") }
        }
    }

    private func endAnswer() {
        guard hearsAnswer else { return }
        hearsAnswer = false
        if Settings.load().micSounds { Chime.playOff() }
        show()
    }

    /// The key of a long press went up: the microphone goes off, and the talk ends after the answer.
    private func finishHearing() {
        guard state == .on, let audio, let engine else { return }
        audio.stopHearing()
        engine.finishHearing()
        if Settings.load().micSounds { Chime.playOff() }
        deafened = false
        loading = false
        state = .answering
        let mine = session
        Task {
            await untilDone(engine, audio)
            guard session == mine else { return }
            keepTalk()
            finish()
        }
    }

    /// The last talk with a long press, so that a "yes" in the next one still belongs to its question.
    private var last = KeptTalk<LocalEngine>()
    private func keepTalk() {
        guard let local = engine as? LocalEngine else { return }
        last.keep(local, llm: used?.llm, at: now())
        // It is in memory only, so then it is gone.
        Task {
            try? await Task.sleep(for: .seconds(KeptTalk<LocalEngine>.time + 0.1))
            last.forgetOld(at: now())
        }
    }

    @objc private func flip() { state == .off ? start() : stop() }

    private func start(withKey: Bool = false) {
        guard state == .off else { return }
        if !withKey { last.forget() }
        // The installer ends this app soon.
        guard oneClick?.isBusy != true else { return tell("Blood Drive is updating. You can talk when it opens again.") }
        let settings = inTerminal ?? Settings.load()
        used = settings
        hint = nil
        session += 1
        let mine = session
        let clicked = now()
        state = .starting
        work = Task {
            await closing?.value
            do {
                try settings.checkProvider()
                guard await GeminiNotice.agreed(settings, inTerminal: inTerminal != nil) else { throw CancellationError() }
                if inTerminal != nil {
                    Thread.detachNewThread {
                        _ = readLine()
                        DispatchQueue.main.async { self.quit() }
                    }
                }
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw Problem("The microphone is not allowed. Allow it in System Settings, Privacy & Security, Microphone.")
                }
                try hotKey.register(settings.stopShortcut)
                // "--fang off" for one run: Fang himself reads only the file, so he is not started.
                let fang = !settings.fang && Settings.load().fang ? nil : FangHelper()
                if let place = item.button?.window?.frame {
                    fang?.tell("home \(place.minX) \(place.minY) \(place.width) \(place.height)")
                }
                if fangOff { fang?.tell("off") }
                self.fang = fang
                let speed = LocalVoice.speakerSpeed(settings), audio = await kept.take(speed) ?? LiveAudio(speed: speed)
                if Task.isCancelled { audio.stop(); throw CancellationError() }
                audio.talks = { fang?.talk($0) }
                let control = control(settings)
                self.control = control
                let before = last.take(llm: settings.llm, at: now())
                let engine = try makeEngine(settings, audio, control, after: before)
                engine.onEnd = { [weak self] problem in DispatchQueue.main.async {
                    guard let self, self.session == mine else { return }
                    self.stop()
                    if let problem { self.tell(problem) }
                } }
                engine.onNotice = { [weak self] text in DispatchQueue.main.async { if self?.session == mine { self?.notice = text.isEmpty ? nil : text; self?.show() } } }
                front.hear(nil)
                engine.onHeard = { [weak self] text in DispatchQueue.main.async { if self?.session == mine { self?.front.hear(text) } } }
                // Off the audio thread, because the engine asks the speaker what it does now.
                audio.devicesChanged = { [weak engine] in DispatchQueue.global(qos: .userInitiated).async { engine?.devicesChanged() } }
                self.audio = audio
                self.engine = engine
                (engine as? LocalEngine)?.holdKey(keyIsDown)
                (engine as? LocalEngine)?.keyStarted = withKey
                try await engine.start()
                try Task.checkCancellation()
                // Off the main thread, so that the app sees at once when the key goes up.
                try await Task.detached { try audio.start { engine.hear($0) } }.value
                try Task.checkCancellation()
                engine.devicesChanged()
                let started = now()
                while !audio.hears {
                    guard now() - started < Self.patience else { throw Problem(Self.noSound) }
                    try await Task.sleep(for: .milliseconds(20))
                }
                state = .on
                watch(audio, mine)
                if settings.micSounds { audio.playChime() }
                log(String(format: "Listening %.1f seconds after the click", now() - clicked))
                if inTerminal != nil {
                    showActions(settings)
                    print("Listening (\(settings.mode.rawValue)). Talk at any time, also over the answer. "
                        + "Press Return to quit, or \(settings.stopShortcut.symbols) in any app.")
                }
            } catch {
                let cancelled = error is CancellationError || Task.isCancelled
                finish()
                if !cancelled { tell("\(error)") }
                if inTerminal != nil { await closing?.value; exit(cancelled ? 0 : 1) }
            }
        }
    }

    private static let patience = 10.0
    private static let noSound = "No sound comes from the microphone, so it is off again. Check the microphone and the speaker in System Settings, Sound. Then click Start Talking."

    /// Shows the hourglass while no sound arrives, such as after a change of speaker, and ends the talk if it stays away.
    private func watch(_ audio: LiveAudio, _ mine: Int) {
        Task {
            var last = now()
            while session == mine, state == .on {
                if audio.hears { last = now() }
                if deafened == audio.hears { deafened.toggle(); show() }
                if let engine, loading != engine.isLoading { loading.toggle(); show() }
                if now() - last > Self.patience {
                    stop()
                    tell(Self.noSound)
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func stop() {
        last.forget()
        guard state != .off else { return }
        // A start that is under way ends in its own catch, because a model can't stop loading halfway. What it heard no longer counts.
        if state == .starting {
            work?.cancel()
            audio?.giveUp()
            if let engine { Task { await engine.close() } }
            return
        }
        finish()
        if inTerminal != nil { quit() }
    }

    /// The microphone is off when this returns. The rest of the session closes after it.
    private func finish() {
        hotKey.unregister()
        audio?.stop()
        audio = nil
        // Also when a talk ends by itself. Before the first sound from the microphone there was no "on" either.
        if state == .on || hearsAnswer, Settings.load().micSounds { Chime.playOff() }
        hearsAnswer = false
        fang?.end()
        fang = nil
        session += 1
        if let engine { closing = Task { await engine.close() } }
        engine = nil
        control = nil
        used = nil
        notice = nil
        deafened = false
        loading = false
        state = .off
        kept.talkEnded()
        keepSound()
    }

    /// With a window left open, macOS thinks that the app still runs and does not start it again.
    func applicationWillTerminate(_ notification: Notification) { windows.filter(\.isRunning).forEach { $0.terminate() } }

    private var quitting = false

    /// In the downloaded app, everything of it ends: also the background app and the launcher. This program is the last.
    @objc private func quit() {
        guard inTerminal == nil, let app = OneApp.current else { return leave() }
        guard !quitting else { return }
        quitting = true
        Task {
            defer { quitting = false }
            do {
                let gone = try await Task.detached {
                    try Background.quit(app) { DispatchQueue.main.sync { MainActor.assumeIsolated { Self.quitsAnyway("Quit") } } }
                }.value
                if gone { leave() }
            } catch { tell("\(error)", title: "Blood Drive did not quit") }
        }
    }

    private static func quitsAnyway(_ what: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Blood Drive is still doing a task. \(what) anyway?"
        alert.addButton(withTitle: what)
        alert.addButton(withTitle: "Cancel")
        NSApplication.shared.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func leave() {
        work?.cancel()
        windows.filter(\.isRunning).forEach { $0.terminate() }
        let wasOn = state == .on
        if state != .off { finish() }
        Task {
            await closing?.value
            // Lets the last heartbeat play.
            if wasOn { try? await Task.sleep(for: .milliseconds(700)) }
            exit(0)
        }
    }

    private func tell(_ text: String, title: String = "Blood Drive could not start to listen") {
        log(text)
        guard inTerminal == nil else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApplication.shared.activate()
        alert.runModal()
    }

    @objc private func openSettings() { open([]) }
    @objc private func openReports() { open(["reports"]) }

    private var windows: [Process] = []

    private func open(_ page: [String]) {
        let window = Process()
        window.executableURL = Bundle.main.executableURL
        window.arguments = ["window"] + page
        window.standardInput = FileHandle.nullDevice
        // The window is a program of its own. Its button for the update asks this one.
        let words = Pipe()
        window.standardOutput = words
        window.environment = ProcessInfo.processInfo.environment.merging([Updates.asks: "1"]) { $1 }
        words.fileHandleForReading.readabilityHandler = { [weak self] file in
            let said = file.availableData
            if said.isEmpty { file.readabilityHandler = nil }
            let lines = String(decoding: said, as: UTF8.self).split(separator: "\n").map(String.init)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if lines.contains(Updates.request) { self.getUpdate() }
                if lines.contains(OldOffer.request) { self.replaceNow() }
                // The window can close while it waits for the keys.
                if let last = lines.last(where: TalkKeyTaken.words.contains) ?? (said.isEmpty ? TalkKeyTaken.words[1] : nil) {
                    self.choosesKeys = last == TalkKeyTaken.words[0]
                    self.takeTalkKey()
                    self.keepSound()
                }
            } }
        }
        do { try window.run() } catch { return log("Could not open the settings: \(error)") }
        windows = windows.filter(\.isRunning) + [window]
        // The click made this app the one in use, so it may hand that on.
        if let app = NSRunningApplication(processIdentifier: window.processIdentifier) { NSApplication.shared.yieldActivation(to: app) }
    }
}

/// The words of the offer to replace what install.sh put on this Mac.
@MainActor
enum OldOffer {
    static let text = "The Blood Drive that you built yourself is still on this Mac, in the folder \"Blood Drive\" in Applications. Replace it, so that only one of them works."
    /// How the Settings window asks the app for it. The app has asked for no second click then.
    nonisolated static let request = "replace the old install"

    static func confirm() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace the Blood Drive that you built yourself?"
        alert.informativeText = """
            It is in the folder "Blood Drive" in Applications. This one takes its place and can update itself. \
            Your settings, records and keys stay. macOS will ask for its permissions again.
            """
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Not Now")
        NSApplication.shared.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// The window that opens with the app. It says where the icon is, and does the same as the first item of the menu.
@MainActor
struct FrontWindow {
    let window: NSWindow
    private let note = NSTextField(labelWithString: "")
    private let button: NSButton
    private let closing = NSTextField(labelWithString: "")
    private let news = NSTextField(labelWithString: "")
    private let heard = NSTextField(labelWithString: "")
    private let update: NSStackView, old: NSStackView
    /// In the downloaded app, the person knows only one name.
    static let name = OneApp.current == nil ? "Blood Drive Voice" : Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Blood Drive"
    static let goesOn = "You can close this window. \(name) goes on."
    static let staysOn = "If you close this window, the microphone stays on."

    init(_ target: AnyObject?, startStop: Selector?, settings: Selector?, update getUpdate: Selector?, replace: Selector? = nil, keep: Selector? = nil) {
        button = NSButton(title: "Start Talking", target: target, action: startStop)
        button.keyEquivalent = "\r"
        let title = NSTextField(labelWithString: "\(Self.name) is running")
        title.font = .boldSystemFont(ofSize: 15)
        let text = NSTextField(wrappingLabelWithString: """
            Its drop icon is in the menu bar, at the top right of the screen. If you don't see it there, open \(Self.name) again to get back to this window.
            """)
        text.preferredMaxLayoutWidth = 360
        note.textColor = .secondaryLabelColor
        heard.textColor = .secondaryLabelColor
        heard.lineBreakMode = .byTruncatingTail
        heard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        news.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        update = NSStackView(views: [news, NSButton(title: Updates.button, target: target, action: getUpdate)])
        update.isHidden = true
        let older = NSTextField(wrappingLabelWithString: OldOffer.text)
        older.preferredMaxLayoutWidth = 400
        old = NSStackView(views: [older, NSStackView(views: [NSButton(title: "Keep Both", target: target, action: keep), NSButton(title: "Replace…", target: target, action: replace)])])
        old.orientation = .vertical
        old.alignment = .leading
        old.isHidden = true
        let buttons = NSStackView(views: [NSButton(title: "Settings…", target: target, action: settings), button])
        let all = NSStackView(views: [title, text, closing, note, heard, buttons, old, update])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 12
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = Self.name
        window.isReleasedWhenClosed = false
        window.contentView = all
        // Wide enough for the longest note, so that the window keeps its size during a talk.
        window.setContentSize(NSSize(width: 440, height: all.fittingSize.height))
        window.center()
    }

    /// The last sentence, so that the person can see a word that was heard wrong. It is in no file.
    func hear(_ text: String?) {
        heard.stringValue = text.map { "Heard: \($0)" } ?? " "
        heard.toolTip = text
    }

    func show(_ note: String, _ button: String, _ canPress: Bool, listens: Bool, update: Updates.Version?, old: Bool = false) {
        closing.stringValue = listens ? Self.staysOn : Self.goesOn
        if let update { news.stringValue = "Version \(update) is available" }
        if self.update.isHidden != (update == nil) || self.old.isHidden == old, let all = window.contentView {
            self.update.isHidden = update == nil
            self.old.isHidden = !old
            let top = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            window.setContentSize(NSSize(width: 440, height: all.fittingSize.height))
            window.setFrameTopLeftPoint(top)
        }
        self.note.stringValue = note
        self.button.title = button
        self.button.isEnabled = canPress
    }
}

/// Asked once, before the first Gemini session, because the sound then leaves this Mac.
@MainActor
enum GeminiNotice {
    static let key = "gemini_notice"
    static let title = "Gemini sends your voice to Google"
    static let text = """
        While you talk with Gemini, everything the microphone hears goes to Google, also when you are not talking to it. \
        Google charges for each minute that you are connected.

        The voice on this Mac is free and sends nothing. You can change this at any time in Settings.
        """

    static func agreed(_ settings: Settings, inTerminal: Bool) async -> Bool {
        guard settings.mode == .gemini, GeminiEngine.testServer == nil, !Settings.isOn(key) else { return true }
        let yes: Bool
        if inTerminal {
            print("\(title)\n\n\(text)\n\nType yes to go on: ", terminator: "")
            fflush(stdout)
            // Off the main thread, so that the app still answers. The thread that waits for Return starts after it.
            yes = await Task.detached { readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "yes" }.value
        } else {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Use Gemini")
            NSApplication.shared.activate()
            yes = alert.runModal() == .alertSecondButtonReturn
        }
        guard yes else { return false }
        do { try Settings.write(key, true) } catch { log("The answer could not be saved, so you will be asked again: \(error)") }
        return true
    }
}
