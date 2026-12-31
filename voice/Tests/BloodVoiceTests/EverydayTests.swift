import AppKit
import XCTest
@testable import BloodVoice

@MainActor
final class EverydayTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("settings.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bd-everyday-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func ids(_ path: String) -> String? {
        ["/A/Notes.app": "com.apple.Notes", "/A/Mail.app": "com.apple.mail", "/A/Terminal.app": "com.apple.Terminal", "/A/Claude.app": "com.anthropic.claudefordesktop"][path]
    }
    private let paths = ["/A/Terminal.app", "/A/Notes.app", "/A/Mail.app", "/A/Claude.app", "/A/Unknown.app", "/A/Notes.app"]

    func testOnlyKnownAppsThatNobodyBlocked() {
        let all = Everyday.known(paths, blocked: [], id: ids)
        XCTAssertEqual(all.map(\.name), ["Mail", "Notes"])
        XCTAssertEqual(all.map(\.open), [true, false])
        XCTAssertEqual(Everyday.known(paths, blocked: ["COM.apple.notes"], id: ids).map(\.name), ["Mail"])
        XCTAssertEqual(Everyday.known(paths, blocked: ["/A/Mail.app"], id: ids).map(\.name), ["Notes"])
        XCTAssertEqual(Everyday.known(paths, blocked: nil, id: ids), [])
    }

    func testAnAnswerStaysAndKeepsTheOtherSettings() throws {
        try Settings.write("blocked_apps", ["com.example.x"], to: file)
        let notes = Everyday.known(paths, blocked: [], id: ids)[1]
        XCTAssertFalse(Everyday.isAllowed(notes, in: folder))
        XCTAssertFalse(Settings.isOn(Everyday.askedKey, in: file))
        try Everyday.save([notes], in: file)
        XCTAssertEqual(Everyday.saved(in: file), [notes])
        XCTAssertTrue(Everyday.isAllowed(notes, in: folder) && Settings.isOn(Everyday.askedKey, in: file))
        XCTAssertEqual(AppRules.blocked(in: file), ["com.example.x"])
    }

    /// People with 0.4.0 allowed some apps one by one. Those are not asked about again.
    func testAnEarlierYesCounts() throws {
        let notes = Everyday.known(paths, blocked: [], id: ids)[1]
        let allowed = folder.appendingPathComponent("allowed-apps.json")
        try #"[{"program":"/B/Notes.app/Contents/MacOS/Notes","bundle_id":"com.apple.Notes"}]"#.write(to: allowed, atomically: true, encoding: .utf8)
        XCTAssertFalse(Everyday.isAllowed(notes, in: folder), "another place")
        try #"[{"program":"/A/Notes.app/Contents/MacOS/Notes","bundle_id":"com.apple.Notes"}]"#.write(to: allowed, atomically: true, encoding: .utf8)
        XCTAssertTrue(Everyday.isAllowed(notes, in: folder))
        try FileManager.default.removeItem(at: allowed)
        // A Yes for an assistant is none for the person.
        try #"[{"program":"/A/Notes.app/Contents/MacOS/Notes","bundle_id":"com.apple.Notes","caller":"Claude"}]"#.write(to: folder.appendingPathComponent("allowed-for-assistants.json"), atomically: true, encoding: .utf8)
        XCTAssertFalse(Everyday.isAllowed(notes, in: folder))
    }

    func testTheWindowMarksOnlyThePlainAppsAndReturnAllowsNothing() {
        let apps = Everyday.known(paths, blocked: [], id: ids)
        let (alert, boxes) = EverydayWindow.make(apps, marked: Set(apps.filter { !$0.open }.map(\.path)), first: true)
        XCTAssertEqual(boxes.map(\.title), ["Mail", "Notes"])
        XCTAssertEqual(boxes.map(\.state), [.off, .on])
        XCTAssertEqual(alert.buttons.map(\.title), ["Allow the Marked Apps", "Ask for Each App"])
        XCTAssertFalse(alert.buttons.contains { $0.keyEquivalent == "\r" })
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}")
    }

    /// The background app has the list. None of its apps may be in ours.
    func testNoBlockedAppIsInTheLists() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let never = try String(contentsOf: root.appendingPathComponent("control/never.blood"), encoding: .utf8), rules = try String(contentsOf: root.appendingPathComponent("control/permission.blood"), encoding: .utf8)
        for id in Everyday.plain + Everyday.others {
            XCTAssertFalse(never.lowercased().contains("|\(id.lowercased())|") || rules.lowercased().contains(id.lowercased() + ","), id)
        }
        XCTAssertEqual(Set(Everyday.plain + Everyday.others).count, Everyday.plain.count + Everyday.others.count)
    }
}
