import AppKit
import XCTest
@testable import Fang

/// Shows Fang and one question on the real screen for about 12 seconds, so it only runs with FANG_SCREEN=1.
final class ScreenTests: XCTestCase {
    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date() + seconds) }

    func testOnTheScreen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FANG_SCREEN"] == "1", "Needs FANG_SCREEN=1")
        NSApplication.shared.setActivationPolicy(.accessory)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pet = Pet(), panel = pet.panel, height = NSScreen.screens[0].frame.maxY
        pet.still = { false }
        func target(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x, y: y, width: 48, height: 48) }
        func isAt(_ t: CGRect) -> Bool {
            let him = CGRect(x: pet.position.x - Body.size / 2, y: height - pet.position.y - Body.size / 2, width: Body.size, height: Body.size)
            return panel.isVisible && panel.alphaValue == 1 && !him.contains(CGPoint(x: t.midX, y: t.midY)) && him.intersects(t)
        }

        // He is there at once, and leaves after the action.
        pet.act(target(400, 400))
        XCTAssertTrue(isAt(target(400, 400)))
        wait(0.5)
        XCTAssertTrue(isAt(target(400, 400)))
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, front, "the app in front stays in front")
        XCTAssertFalse(panel.isKeyWindow)
        wait(0.9)
        XCTAssertFalse(panel.isVisible, "he leaves")

        // Four actions at the speed of the background app: he visits each one.
        let row = [target(400, 400), target(460, 400), target(400, 520), target(900, 300)]
        var visited: [Int] = []
        row.forEach(pet.act)
        for _ in 0..<80 {
            wait(0.01)
            if let i = row.firstIndex(where: isAt), visited.last != i { visited.append(i) }
        }
        XCTAssertEqual(visited, [0, 1, 2, 3])

        // An action during speech, and then only speech: he sits still at the icon.
        pet.talk(true)
        wait(1.5)
        XCTAssertTrue(panel.isVisible)
        let calm = panel.frame.origin
        XCTAssertGreaterThan(pet.position.y, height - 80)
        wait(0.5)
        XCTAssertEqual(panel.frame.origin, calm, "calm without an action")
        pet.act(target(500, 500))
        XCTAssertTrue(isAt(target(500, 500)), "an action takes him from the icon at once")

        pet.isOn = false
        wait(0.4)
        XCTAssertFalse(panel.isVisible, "the switch works")
        pet.act(target(500, 500))
        XCTAssertFalse(panel.isVisible)
        pet.isOn = true
        wait(0.5)
        XCTAssertTrue(panel.isVisible)

        // The kind of window that Blood Drive uses for its safety question.
        var error: Int32 = 0
        let texts = [kCFUserNotificationAlertHeaderKey: "Test of Fang", kCFUserNotificationAlertMessageKey: "This closes by itself.", kCFUserNotificationAlertTopMostKey: true] as CFDictionary
        let question = CFUserNotificationCreate(nil, 0, kCFUserNotificationCautionAlertLevel, &error, texts)
        wait(1.5)
        XCTAssertTrue(Pet.questionIsOpen())
        XCTAssertEqual(panel.alphaValue, 0, "he is hidden during the question")
        CFUserNotificationCancel(question)
        wait(1.2)
        XCTAssertEqual(panel.alphaValue, 1, "he is back after it")
        pet.talk(false)
        wait(1.2)
        XCTAssertFalse(panel.isVisible)

        // Reduce Motion: he is at the place at once and does not move there.
        pet.still = { true }
        pet.act(target(400, 400))
        XCTAssertTrue(isAt(target(400, 400)))
        pet.act(target(460, 400))
        wait(0.25)
        XCTAssertTrue(isAt(target(460, 400)))
        wait(1.3)
        XCTAssertFalse(panel.isVisible)
    }
}
