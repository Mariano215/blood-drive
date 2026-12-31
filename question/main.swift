// Shows one question of Blood Drive with the buttons No and Yes, and ends. Only the background app starts it.
//
// Standard input: one line of JSON with `question` and `detail`. It then stays open. When it closes, the
// background app stopped or is gone, and the window closes without an answer.
// Standard output: "open" when the window is on the screen, and then "yes" or "no", each on its own line.
//
// Standard error: for each key that arrives, how it arrived and if it counted, but never which key. The test reads it.
//
// Clicks work as in any window. For keys see Keys.swift: they need a real keyboard. The window never takes the keyboard by
// itself. A shortcut or a click makes this program the one in use, and the shortcut answers nothing. When the window closes,
// the app from before is the one in use again.
// No argument, variable or message can answer the question.
import AppKit
import Carbon.HIToolbox

struct Question: Decodable { let question: String, detail: String }

func say(_ word: String) { FileHandle.standardOutput.write(Data("\(word)\n".utf8)) }

/// A window that takes the keyboard only after the person asks for it.
final class Panel: NSPanel {
    /// Only the shortcut or a click sets it, until another app is in use. Without this, macOS can give the window the
    /// keyboard as soon as it opens.
    var mayHaveKeys = false
    override var canBecomeKey: Bool { mayHaveKeys }
    override var canBecomeMain: Bool { false }

    /// macOS decides if and when the program becomes the one in use. Only then does the window get the keyboard.
    func takeKeys() {
        mayHaveKeys = true
        guard !NSApp.isActive else { return makeKeyAndOrderFront(nil) }
        NSApp.activate()
        // Without an answer of macOS the wish ends, so nothing takes the keyboard much later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { if !NSApp.isActive { self?.mayHaveKeys = false } }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { takeKeys() }
        super.sendEvent(event)
    }
}

/// The first click counts, also while another app is in use.
final class AnswerButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Asker: NSObject, NSWindowDelegate {
    /// The last app in use that is not this one.
    var before = NSWorkspace.shared.frontmostApplication
    private let panel = Panel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    private let no = AnswerButton(title: "No", target: nil, action: nil), yes = AnswerButton(title: "Yes", target: nil, action: nil)
    private let hint = NSTextField(labelWithString: "")
    private var keys = Keys()
    private var shortcut = false
    /// If this program is the one in use, and if its window has the keyboard. Keys count only while both are true.
    private var active = false, key = false, listens = false
    private var shown = 0.0

    /// Clicks in the first moment were meant for what was there before.
    private static let early = 0.5
    private static let toFront = "To answer by keyboard, press ⌃⌥A first."

    func show(_ q: Question) {
        let title = NSTextField(wrappingLabelWithString: q.question), detail = NSTextField(wrappingLabelWithString: q.detail)
        title.font = .boldSystemFont(ofSize: 14)
        for label in [title, detail] {
            label.isSelectable = false
            label.preferredMaxLayoutWidth = 400
        }
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        for (button, action) in [(no, #selector(sayNo)), (yes, #selector(sayYes))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        }
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [space, no, yes])
        let all = NSStackView(views: [title, detail, buttons, hint])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 12
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 16, right: 20)
        buttons.widthAnchor.constraint(equalToConstant: 400).isActive = true
        all.widthAnchor.constraint(equalToConstant: 440).isActive = true
        panel.title = "Blood Drive"
        panel.contentView = all
        panel.delegate = self
        // Keys.swift decides what a key does, and not AppKit.
        panel.autorecalculatesKeyViewLoop = false
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setContentSize(all.fittingSize)
        panel.center()
        shortcut = registerShortcut()
        mark()
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            MainActor.assumeIsolated { if event.type == .keyDown { self?.pressed(event) } }
            // Never on to a button, which would also take a key that a program sent.
            return nil
        }
        shown = ProcessInfo.processInfo.systemUptime
        panel.orderFrontRegardless()
        say("open")
        NSAccessibility.post(element: panel, notification: .created)
    }

    func toFront() { panel.takeKeys() }

    func windowDidBecomeKey(_ notification: Notification) { changed(key: true) }
    func windowDidResignKey(_ notification: Notification) { changed(key: false) }

    /// Without the shortcut or a click, the app from before gets its place back at once.
    func becameActive() {
        guard panel.mayHaveKeys else { return giveBack() }
        changed(active: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func resignedActive() {
        panel.mayHaveKeys = false
        changed(active: false)
    }

    func giveBack() {
        guard let before, !before.isTerminated else { return NSApp.deactivate() }
        NSApp.yieldActivation(to: before)
        before.activate()
    }

    private func changed(active: Bool? = nil, key: Bool? = nil) {
        self.active = active ?? self.active
        self.key = key ?? self.key
        let now = self.active && self.key
        guard now != listens else { return }
        listens = now
        if now { keys.begin(at: ProcessInfo.processInfo.systemUptime) } else { keys.end() }
        mark()
    }

    private func pressed(_ event: NSEvent) {
        let from = event.cgEvent
        let real = from.map { Keys.isReal(sender: $0.getIntegerValueField(.eventSourceUnixProcessID), state: $0.getIntegerValueField(.eventSourceStateID)) } ?? false
        let modified = !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        let result = keys.press(.init(code: event.keyCode, modified: modified, repeated: event.isARepeat, real: real, time: event.timestamp))
        let late = ProcessInfo.processInfo.systemUptime - event.timestamp
        let counted = switch result { case .nothing: "did not count"; case .refused: "was refused"; case .moved, .answer: "counted" }
        FileHandle.standardError.write(Data("a key \(counted): process \(from?.getIntegerValueField(.eventSourceUnixProcessID) ?? -1), state \(from?.getIntegerValueField(.eventSourceStateID) ?? -1), window listens \(listens), with a modifier \(modified), repeated \(event.isARepeat), \(String(format: "%.3f", late)) s old\n".utf8))
        switch result {
        case .nothing: break
        case .moved: mark()
        case .answer(let button): answer(button)
        case .refused: hint.stringValue = "Another program sent that key. Use your keyboard, or click."
        }
    }

    /// A ring around the button that Return would press.
    private func mark() {
        let on = listens
        for (button, which) in [(no, Keys.Button.no), (yes, .yes)] {
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            button.layer?.borderColor = NSColor.keyboardFocusIndicatorColor.cgColor
            button.layer?.borderWidth = on && keys.marked == which ? 3 : 0
        }
        hint.stringValue = on ? "Tab moves between No and Yes. Return answers. Escape is No." : shortcut ? Self.toFront : "Click No or Yes."
    }

    @objc private func sayNo() { answer(.no) }
    @objc private func sayYes() {
        guard ProcessInfo.processInfo.systemUptime - shown >= Self.early else { return }
        answer(.yes)
    }

    private func answer(_ button: Keys.Button) {
        // First, because Blood Drive can go on in that app as soon as it has the answer.
        if NSApp.isActive { giveBack() }
        say(button == .yes ? "yes" : "no")
        exit(0)
    }

    /// Control, Option and A, only while this window is open. False if another app has it. Then the mouse still works.
    private func registerShortcut() -> Bool {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let made = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { asker.toFront() }
            return noErr
        }, 1, &kind, nil, nil)
        var key: EventHotKeyRef?
        return made == noErr && RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x424C_4451, id: 1),
                                                    GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key) == noErr
    }
}

guard let line = readLine(), let question = try? JSONDecoder().decode(Question.self, from: Data(line.utf8)) else { exit(2) }
Thread.detachNewThread {
    while getchar() != EOF {}
    DispatchQueue.main.async { MainActor.assumeIsolated {
        if NSApp.isActive { asker.giveBack() }
        _exit(3)
    } }
    // Also if the program hangs.
    sleep(1)
    _exit(3)
}
let asker = MainActor.assumeIsolated { Asker() }
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { asker.becameActive() } }
    NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { asker.resignedActive() } }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { if let app = NSWorkspace.shared.frontmostApplication, app != .current { asker.before = app } }
    }
    // The window needs a running app to appear.
    DispatchQueue.main.async { MainActor.assumeIsolated {
        asker.show(question)
        if app.isActive { asker.becameActive() }
    } }
    app.run()
}
