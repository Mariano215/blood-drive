import AppKit
import XCTest
@testable import Fang

final class FangTests: XCTestCase {
    let area = CGRect(x: 0, y: 60, width: 1512, height: 880)

    func testStandsAtACornerAndHidesNoControl() {
        let far = CGPoint(x: 0, y: 900)
        let targets = [
            CGRect(x: 700, y: 400, width: 48, height: 48), CGRect(x: 0, y: 60, width: 60, height: 20),
            CGRect(x: 1480, y: 60, width: 32, height: 32), CGRect(x: 200, y: 942, width: 40, height: 38),
            CGRect(x: 100, y: 300, width: 900, height: 500), CGRect(x: 10, y: 500, width: 1490, height: 30),
        ]
        for t in targets {
            for mouse in [far, CGPoint(x: t.midX, y: t.minY - 20), CGPoint(x: t.midX, y: t.midY)] {
                let p = Spot.at(t, in: area, mouse: mouse)
                let him = CGRect(x: p.x - Body.size / 2, y: p.y - Body.size / 2, width: Body.size, height: Body.size)
                XCTAssertTrue(area.contains(him), "\(t) \(p)")
                let hidden = him.intersection(t)
                XCTAssertTrue(hidden.isNull || min(hidden.width, hidden.height) <= Spot.overlap(t) + 0.1, "\(t) \(p)")
                XCTAssertFalse(him.contains(CGPoint(x: t.midX, y: t.midY)), "\(t) \(p)")
                // Below a title in the menu bar is the only place for it.
                if t.maxY < area.maxY { XCTAssertGreaterThan(distance(p, mouse), Body.size / 2, "\(t) \(p)") }
            }
        }
        // A window that fills the screen has no place beside it.
        let p = Spot.at(area, in: area, mouse: far)
        XCTAssertTrue(area.contains(p))
        XCTAssertGreaterThan(p.y, area.maxY - 40)
    }

    func testStaysCloseBehindFastActions() {
        XCTAssertEqual(Spot.flipped(CGRect(x: 5, y: 10, width: 20, height: 30), mainHeight: 100), CGRect(x: 5, y: 60, width: 20, height: 30))
        for n in 1...Spot.most {
            let late = (1...n).reduce(0) { $0 + Spot.stay(waiting: $1) }
            XCTAssertLessThan(late, 1.3, "\(n) actions")
        }
        XCTAssertGreaterThan(Spot.stay(waiting: 1), Pet.dartTime)
    }

    func testTheSwitch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let s = Switch(file: file)
        XCTAssertTrue(s.isOn)
        for (text, on) in [(#"{"other": 5}"#, true), (#"{"fang": false}"#, false), ("broken", true)] {
            try Data(text.utf8).write(to: file)
            XCTAssertEqual(s.isOn, on, text)
        }
    }

    func testSeesAChangeFromTheSettingsWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Switch(file: folder.appendingPathComponent("settings.json"))
        let seen = expectation(description: "change")
        seen.assertForOverFulfill = false
        let watch = s.watch { if !s.isOn { seen.fulfill() } }
        try Data(#"{"fang": false}"#.utf8).write(to: s.file, options: .atomic)
        wait(for: [seen], timeout: 2)
        watch?.cancel()
    }

    func testFollowsItsOrders() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // The file is damaged, so "off" is only in the order.
        try Data("broken".utf8).write(to: file)
        _ = NSApplication.shared
        let pet = Pet(), orders = Orders(pet, Switch(file: file))
        XCTAssertTrue(pet.isOn)
        orders.obey("off")
        XCTAssertFalse(pet.isOn)
        orders.obey("on")
        XCTAssertTrue(pet.isOn)
        orders.obey("home 10.5 20 30 -40")
        orders.obey("home 1 2")
        orders.obey("")
        XCTAssertEqual(pet.home(), CGRect(x: 10.5, y: 20, width: 30, height: -40))
        try Data(#"{"fang": false}"#.utf8).write(to: file)
        orders.obey("on")
        XCTAssertFalse(pet.isOn, "the choice in the file counts")
    }

    /// Against a small server that speaks as the background app does.
    func testHearsThePlaces() throws {
        let path = "/tmp/fang-\(getpid()).sock"
        unlink(path)
        defer { unlink(path) }
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        listen(server, 1)
        let heard = expectation(description: "places")
        heard.expectedFulfillmentCount = 2
        var places: [CGRect] = []
        Watcher.start(path) { places.append($0); heard.fulfill() }
        let client = accept(server, nil, nil)
        var request = [UInt8](repeating: 0, count: 100)
        let n = read(client, &request, 100)
        XCTAssertEqual(String(decoding: request[0..<max(n, 0)], as: UTF8.self), "{\"id\":1,\"op\":\"watch\"}\n")
        // One line comes in two parts.
        for part in [#"{"id":1,"ok":true}"# + "\n" + #"{"id":1,"ok":true,"place":{"x":1,"y":2.5,"#, #""width":3,"height":4}}"# + "\n" + #"{"id":1,"ok":true,"place":{"x":-9,"y":0,"width":1,"height":1}}"# + "\n"] {
            _ = part.withCString { write(client, $0, strlen($0)) }
            usleep(20_000)
        }
        wait(for: [heard], timeout: 2)
        XCTAssertEqual(places, [CGRect(x: 1, y: 2.5, width: 3, height: 4), CGRect(x: -9, y: 0, width: 1, height: 1)])
        // An older app does not know it. He does not ask again.
        let no = #"{"id":1,"ok":false}"# + "\n"
        _ = no.withCString { write(client, $0, strlen($0)) }
        close(client)
    }

    func testAPackagedAppUsesItsOwnArt() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let art = try XCTUnwrap(Body.file("wing", in: .main)).deletingLastPathComponent()
        try FileManager.default.copyItem(at: art, to: resources.appendingPathComponent("Art"))
        let found = try XCTUnwrap(Body.file("wing", in: try XCTUnwrap(Bundle(url: app))))
        XCTAssertTrue(found.path.contains("Contents/Resources/Art"), found.path)
    }

    func testTakesNoClicksOrKeys() {
        let panel = Pet().panel
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    }

    func testTheArtIsThere() {
        for name in ["wing", "idle", "talking"] { XCTAssertNotNil(Body.art(name), name) }
    }
}
