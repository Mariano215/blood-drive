import XCTest
@testable import BloodVoice

/// The names that people say for an app, and the apps that they add by hand.
final class NamesTests: XCTestCase {
    private let apps = ["Calculator", "Comfy Desktop", "DaVinci Resolve", "Docker", "GitHub Desktop", "Google Chrome", "LM Studio", "Music", "OBS Studio", "TextEdit", "Xcode"]

    func testNamesThatPeopleSay() {
        for name in ["ComfyUI", "comfy UI", "Comfy U I", "Comfy", "Comfy Desktop", "the comfy app"] {
            XCTAssertEqual(directRequest("Open \(name).", installed: { apps }, others: [:])?.app, "Comfy Desktop", name)
            XCTAssertEqual(directRequest("Please close \(name)", installed: { apps }, others: [:])?.tool, "close_app", name)
            XCTAssertEqual(Apps.match("ComfyUI", said: "could you maybe open \(name) for that", installed: apps, others: [:]), .one("Comfy Desktop"), name)
        }
        XCTAssertEqual(directRequest("open OBS", installed: { apps }, others: [:])?.app, "OBS Studio")
        XCTAssertEqual(directRequest("open github", installed: { apps }, others: [:])?.app, "GitHub Desktop")
        XCTAssertEqual(directRequest("would you close afari for me", installed: { apps + ["Safari"] }, others: [:])?.app, "Safari")
        XCTAssertNil(directRequest("open mops", installed: { ["Mail", "Maps"] }, others: [:]))
        // An exact name comes first. Two apps that fit are no clear request, and neither is a word that is no name.
        XCTAssertEqual(directRequest("open comfy", installed: { apps + ["Comfy"] }, others: [:])?.app, "Comfy")
        XCTAssertNil(directRequest("open comfy", installed: { apps + ["Comfy Studio"] }, others: [:]))
        for text in ["open desktop", "open studio", "open the app", "close the ui", "open the comfy chair"] { XCTAssertNil(directRequest(text, installed: { apps }, others: [:]), text) }
    }

    func testAnotherNameThatTheUserGave() {
        let others = ["mypictures": "Comfy Desktop", "gone": "Not Here"]
        XCTAssertEqual(directRequest("open my pictures", installed: { apps }, others: others)?.app, nil, "“my” is left out, so only the whole name counts")
        XCTAssertEqual(directRequest("close the render box", installed: { apps }, others: ["renderbox": "Comfy Desktop"])?.app, "Comfy Desktop")
        XCTAssertEqual(Apps.match("Render Box", said: "can you open render box and wait", installed: apps, others: ["renderbox": "Comfy Desktop"]), .one("Comfy Desktop"))
        XCTAssertNil(directRequest("open gone", installed: { apps }, others: others))
        // The name of an installed app stays its own.
        XCTAssertEqual(directRequest("open music", installed: { apps }, others: ["music": "Comfy Desktop"])?.app, "Music")
    }

    func testAnAppThatTheUserAdds() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try makePrivateFolder(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        let comfy = AppRules.Added(path: "/Users/x/Tools/Comfy Desktop.app", bundleID: "com.x.comfy", names: ["ComfyUI"])
        try AppRules.setBlocked(["com.apple.Notes"], in: file)
        try AppRules.setAdded([comfy], in: file)
        XCTAssertEqual(AppRules.added(in: file), [comfy])
        XCTAssertEqual(AppRules.blocked(in: file), ["com.apple.Notes"])
        try #"{"added_apps":[5,{"path":"x.app","bundle_id":"a"},{"path":"/a.app"},{"path":"/b.app","bundle_id":"b"}]}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(AppRules.added(in: file).map(\.name), ["b"])

        func problem(_ path: String, _ id: String, _ added: [AppRules.Added] = []) -> String? {
            AppRules.problem(adding: .init(path: path, bundleID: id), to: added, blocked: ["com.apple.Notes"], installed: ["/Applications/Tool.app"])
        }
        XCTAssertNil(problem("/Users/x/Other.app", "com.x.other"))
        XCTAssertNil(problem("/Applications/Tool.app", "com.x.tool"))
        XCTAssertTrue(problem("/Users/x/tool.app", "com.x.tool")?.contains("/Applications/Tool.app") ?? false)
        XCTAssertNotNil(problem("/Users/y/Comfy Desktop.app", "com.x.comfy", [comfy]))
        XCTAssertNotNil(problem("/System/Applications/Notes.app", "com.apple.notes"))
        XCTAssertNotNil(problem("/Users/x/None.app", ""))
        XCTAssertNotNil(problem("/Applications/Blood Drive.app", "io.github.mariano215.blood-drive"))

        let box = AppRules.Added(path: "/Users/x/Box.app", bundleID: "com.x.box")
        func name(_ name: String) -> String? { AppRules.problem(name: name, for: box, added: [comfy, box], installed: apps) }
        XCTAssertNil(name("Render Box"))
        XCTAssertTrue(name("text edit")?.contains("TextEdit") ?? false)
        XCTAssertTrue(name("comfy ui")?.contains("Comfy Desktop") ?? false)
        XCTAssertNotNil(name("!"))
    }

    /// The same way as the button, only without the panel. After each choice, the app is in the list and in the file, or there is a reason.
    @MainActor func testEachChoiceOfAnAppToAddShowsWhatHappened() async throws {
        // Without a folder of its own, this would change the real settings.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_DRIVE_DIR"] != nil, "Needs BLOOD_DRIVE_DIR")
        let before = try? Data(contentsOf: Settings.file)
        defer { if let before { try? before.write(to: Settings.file) } else { try? FileManager.default.removeItem(at: Settings.file) } }
        try? FileManager.default.removeItem(at: Settings.file)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), model = SettingsModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        func app(_ name: String, _ id: String?) throws -> URL {
            let url = folder.appendingPathComponent(name + ".app"), inside = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: id.map { ["CFBundleIdentifier": $0] } ?? [:], format: .xml, options: 0).write(to: inside.appendingPathComponent("Info.plist"))
            return url
        }
        func pick(_ url: URL, allows: Bool = false) async -> (added: Bool, note: String) {
            model.add(url) { _ in allows }
            let note = model.addNote
            // macOS makes the window active again after the panel.
            await model.refresh()
            XCTAssertEqual(model.addNote, note)
            let there = AppRules.added().contains { $0.path == AppRules.real(url).path }
            XCTAssertEqual(model.added, AppRules.added())
            return (there, note)
        }
        func adds(_ url: URL, allows: Bool = false) async { let got = await pick(url, allows: allows); XCTAssertTrue(got.added && got.note.isEmpty, "\(url.path): \(got)") }
        func refuses(_ url: URL, _ reason: String, isThere: Bool = false) async { let got = await pick(url); XCTAssertTrue(got.added == isThere && got.note.contains(reason), "\(url.path): \(got)") }

        // The list comes from the command in the app, which is not here. No other part of Blood Drive runs in this test.
        model.builtIn = [.init(id: "com.apple.Terminal", name: "Terminal")]
        await adds(try app("Paint Box", "com.x.paint"))
        await refuses(try app("Paint Box", "com.x.paint"), "in the list already", isThere: true)
        await adds(URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        if FileManager.default.fileExists(atPath: safari.path) { await adds(safari) }
        let link = folder.appendingPathComponent("Link.app"), far = try app("Far", "com.x.far")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: far)
        await adds(link)
        await refuses(try app("Notes", "com.x.notes"), "another app with the name Notes")
        await refuses(try app("Empty", nil), "has no identifier")
        await refuses(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), "still blocked")
        await adds(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), allows: true)
        try AppRules.setBlocked(["com.x.never"])
        await refuses(try app("Never", "com.x.never"), "may never touch")
        try "{".write(to: Settings.file, atomically: true, encoding: .utf8)
        await refuses(try app("Late", "com.x.late"), "damaged")
    }
}
