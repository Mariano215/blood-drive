import AppKit
import SwiftUI
import XCTest
@testable import BloodVoice

/// With a stand-in for the command, so no test touches the settings of Claude. mcp_test.py tests the command itself.
final class ClaudePageTests: XCTestCase {
    private var place = URL(fileURLWithPath: "/")
    private var link: ClaudeLink { ClaudeLink(client: place.appendingPathComponent("blood-drive")) }

    override func setUpWithError() throws {
        place = FileManager.default.temporaryDirectory.appendingPathComponent("claude-page-\(UUID())")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try """
        #!/bin/sh
        cd "$(dirname "$0")"
        case "$*" in
          "connect status") cat states ;;
          connect*) [ -t 0 ] && [ -t 2 ] || { echo "no terminal" >&2; exit 2; }
            printf 'Notice for %s.\\nTo Anthropic.\\n\\nType yes to go on:\\n' "$2" >&2
            read answer; echo "$2 $answer" >> answers
            [ "$answer" = yes ] || { echo "Nothing was changed." >&2; exit 1; }
            echo "Claude can use it now." >&2 ;;
          disconnect*) echo "$2 is off." >&2 ;;
        esac
        """.write(to: link.client, atomically: false, encoding: .utf8)
        chmod(link.client.path, 0o755)
        try states("off", "missing")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: place) }

    private func states(_ code: String, _ app: String) throws {
        try "claude-code \(code)\nclaude-app \(app)\n".write(to: place.appendingPathComponent("states"), atomically: false, encoding: .utf8)
    }

    private func answers() -> String { (try? String(contentsOf: place.appendingPathComponent("answers"), encoding: .utf8)) ?? "" }

    func testItConnectsOnlyAfterTheNotice() {
        var seen: [String] = []
        XCTAssertEqual(link.states(), [.code: .off, .app: .missing])
        XCTAssertEqual(answers(), "")
        let no = link.connect(.code) { seen.append($0); return false }
        XCTAssertFalse(no.done)
        XCTAssertEqual(no.text, "Nothing was changed.")
        let yes = link.connect(.app) { seen.append($0); return true }
        XCTAssertTrue(yes.done)
        XCTAssertEqual(yes.text, "Claude can use it now.")
        XCTAssertEqual(seen, ["Notice for claude-code.\nTo Anthropic.", "Notice for claude-app.\nTo Anthropic."])
        XCTAssertEqual(answers(), "claude-code no\nclaude-app yes\n")
        XCTAssertEqual(link.disconnect(.code).text, "claude-code is off.")
        XCTAssertEqual(link.disconnect(.codex).text, "codex is off.")
        // A command that ends without a question, such as without Claude Code, asks the person nothing.
        let gone = ClaudeLink(client: URL(fileURLWithPath: "/usr/bin/false")).connect(.code) { _ in XCTFail("nothing to agree to"); return true }
        XCTAssertFalse(gone.done)
        XCTAssertEqual(ClaudeLink(client: URL(fileURLWithPath: "/nowhere")).states(), [:])
    }

    /// Only with BLOOD_DRIVE_CLIENT, the path of a built command. The home folder must be a temporary one with a stand-in for Claude Code.
    func testTheRealCommand() throws {
        guard let path = ProcessInfo.processInfo.environment["BLOOD_DRIVE_CLIENT"] else { throw XCTSkip("needs a built command") }
        let real = ClaudeLink(client: URL(fileURLWithPath: path))
        XCTAssertEqual(real.states()[.code], .off)
        var notice = ""
        XCTAssertFalse(real.connect(.code) { notice = $0; return false }.done)
        XCTAssertTrue(notice.hasPrefix("Claude can then use the apps on this Mac") && notice.contains("Anthropic") && !notice.contains("Type yes"), notice)
        XCTAssertFalse(real.connect(.app) { notice = $0; return false }.done)
        XCTAssertTrue(notice.contains("sessions elsewhere"), notice)
        XCTAssertEqual(real.states()[.code], .off)
        let end = real.connect(.code) { _ in true }
        XCTAssertTrue(end.done && end.text.hasPrefix("Claude Code can use Blood Drive now."), end.text)
        XCTAssertEqual(real.states()[.code], .on)
        XCTAssertTrue(real.disconnect(.code).done)
        XCTAssertEqual(real.states()[.code], .off)
        XCTAssertEqual(real.states()[.codex], .off)
        XCTAssertFalse(real.connect(.codex) { notice = $0; return false }.done)
        XCTAssertTrue(notice.hasPrefix("Codex can then use") && notice.contains("OpenAI") && !notice.contains("Claude"), notice)
        XCTAssertTrue(real.connect(.codex) { _ in true }.done)
        XCTAssertEqual(real.states()[.codex], .on)
        XCTAssertTrue(real.disconnect(.codex).done)
        XCTAssertEqual(real.states()[.codex], .off)
        XCTAssertEqual(real.states()[.grok], .found)
        XCTAssertFalse(real.connect(.grok) { notice = $0; return false }.done)
        XCTAssertTrue(notice.contains("SpaceXSI"), notice)
    }

    @MainActor func testReturnDoesNotAgree() {
        _ = NSApplication.shared
        let alert = ClaudeModel.question(.app, "Notice")
        XCTAssertEqual(alert.buttons.map(\.title), ["Connect", "Cancel"])
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "")
        XCTAssertEqual(alert.informativeText, "Notice")
    }

    @MainActor func testTheHintComesOnce() async throws {
        _ = NSApplication.shared
        let name = "local.blood-drive-test.\(UUID())", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        var opened = 0
        func start() -> (FrontWindow, ClaudeHint) {
            let front = FrontWindow(nil, startStop: nil, settings: nil, update: nil)
            return (front, ClaudeHint(front.window, in: store) { opened += 1 })
        }
        // Without Claude on this Mac, or with the window closed, it waits for another day. The line is only about Claude.
        try "claude-code missing\nclaude-app missing\ncodex off\ngrok-build found\n".write(to: place.appendingPathComponent("states"), atomically: false, encoding: .utf8)
        var (front, hint) = start()
        await hint.offer(link) { _ in true }
        XCTAssertNil(hint.view)
        try states("missing", "off")
        (front, hint) = start()
        await hint.offer(link) { _ in false }
        XCTAssertNil(hint.view)
        (front, hint) = start()
        let height = front.window.frame.height
        await hint.offer(link) { _ in true }
        let view = try XCTUnwrap(hint.view)
        XCTAssertGreaterThan(front.window.frame.height, height)
        try picture(front.window, "claude-hint")
        func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        XCTAssertEqual(buttons(view).map(\.title), ["No Thanks", "Show Me…"])
        buttons(view)[1].performClick(nil)
        XCTAssertEqual(opened, 1)
        XCTAssertNil(hint.view)
        XCTAssertEqual(front.window.frame.height, height, accuracy: 1)
        (front, hint) = start()
        await hint.offer(link) { _ in true }
        XCTAssertNil(hint.view, "it comes once")
        // Who has connected it already needs no hint, also not later.
        store.removePersistentDomain(forName: name)
        try states("on", "off")
        (front, hint) = start()
        await hint.offer(link) { _ in true }
        XCTAssertNil(hint.view)
        try states("off", "off")
        (front, hint) = start()
        await hint.offer(link) { _ in true }
        XCTAssertNil(hint.view)
    }

    @MainActor func testPictures() async throws {
        guard ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"] != nil else { throw XCTSkip("needs a folder for pictures") }
        _ = NSApplication.shared
        for (name, states, note) in [("off", [ClaudeLink.Program.code: ClaudeLink.State.off, .app: .off, .codex: .off, .grok: .found], ""),
                                     ("on", [.code: .on, .app: .on, .codex: .on, .grok: .found], "Claude Code can use Blood Drive now. Start a new session and ask, for example: Use Blood Drive to work out 6 times 7 in Calculator."),
                                     ("other", [.code: .plugin, .app: .missing, .codex: .missing, .grok: .missing], "")] {
            let window = SettingsWindow.make(SettingsModel(), page: .assistants), model = ClaudeModel()
            let pages = SettingsPages(model: SettingsModel(), page: .assistants, claude: model)
            window.contentViewController = NSHostingController(rootView: pages)
            try await Task.sleep(for: .milliseconds(500))
            model.states = states
            model.note = note
            try await Task.sleep(for: .milliseconds(300))
            window.setContentSize(window.contentViewController!.view.fittingSize)
            try picture(window, "assistants-\(name)")
        }
        guard let path = ProcessInfo.processInfo.environment["BLOOD_DRIVE_CLIENT"] else { return }
        for program in ClaudeLink.Program.allCases {
            var notice = ""
            _ = ClaudeLink(client: URL(fileURLWithPath: path)).connect(program) { notice = $0; return false }
            let alert = ClaudeModel.question(program, notice)
            alert.layout()
            try picture(alert.window, "question-\(program.rawValue)")
        }
    }

    @MainActor private func picture(_ window: NSWindow, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"] else { return }
        let view = try XCTUnwrap(window.contentView?.superview)
        view.layoutSubtreeIfNeeded()
        let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        // The window of a question has no color of its own.
        let whole = NSImage(size: view.bounds.size, flipped: false) { all in
            window.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); all.fill() }
            return picture.draw(in: all, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        try whole.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
}
