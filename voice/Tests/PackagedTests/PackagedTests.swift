import XCTest
@testable import Packaged

/// The parts of the update that need no Sparkle. update_test.py tests the whole.
final class PackagedTests: XCTestCase {
    private var place = URL(fileURLWithPath: "/")
    private var folder: URL { place.appendingPathComponent("d") }

    override func setUpWithError() throws {
        // Short, because the path of a socket has a limit.
        place = URL(fileURLWithPath: "/tmp/bd\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: place) }

    /// A small signed app of the downloaded kind. Its programs end at once.
    private func make(_ path: String, _ version: String) throws -> OneApp {
        let app = place.appendingPathComponent(path), files = FileManager.default
        for program in ["MacOS/Blood Drive", "Helpers/blood_drive"] {
            let file = app.appendingPathComponent("Contents/\(program)")
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(atPath: "/usr/bin/true", toPath: file.path)
            try sign(file)
        }
        let info = ["CFBundleIdentifier": "local.blood-drive-test.unit", "CFBundleExecutable": "Blood Drive", "CFBundleVersion": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try sign(app)
        return try XCTUnwrap(OneApp(app))
    }

    private func sign(_ file: URL) throws {
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", file.path]
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()
        XCTAssertEqual(codesign.terminationStatus, 0)
    }

    /// What `begin` leaves, without its watcher.
    private func begin(_ app: OneApp, to version: String) throws {
        try FileManager.default.createDirectory(at: Trial.place(folder), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: app.url, to: Trial.copy(folder))
        let trial = Trial(app: app.url.path, from: try XCTUnwrap(app.version), to: version)
        try JSONEncoder().encode(trial).write(to: Trial.place(folder).appendingPathComponent("trial.json"))
    }

    private func replace(_ app: OneApp, with version: String) throws -> OneApp {
        try FileManager.default.removeItem(at: app.url)
        return try make("Blood Drive.app", version)
    }

    private func watch() -> [String] {
        var opened: [String] = []
        Trial.watch(in: folder, patience: Trial.Patience(install: 0.5, start: 1)) { opened.append(OneApp.version(at: $0) ?? "?") }
        return opened
    }

    func testTheAppIsFoundFromItsParts() throws {
        let app = try make("Blood Drive.app", "1.0.0")
        XCTAssertEqual(OneApp.around(app.voice)?.url.path, app.url.path)
        XCTAssertEqual(app.version, "1.0.0")
        XCTAssertNil(app.locked)
        // The two apps of a source build are not this kind.
        XCTAssertNil(OneApp.around(place.appendingPathComponent("Blood Drive Voice.app")))
        // macOS runs a download from such a folder until the person moves it.
        XCTAssertNotNil(try make("AppTranslocation/1/d/Blood Drive.app", "1.0.0").misplaced)
    }

    func testAnAppThatCanNotBeReplacedSaysSo() throws {
        let app = try make("Apps/Blood Drive.app", "1.0.0")
        let around = app.url.deletingLastPathComponent().path
        chmod(around, 0o555)
        defer { chmod(around, 0o755) }
        XCTAssertNotNil(app.locked)
        XCTAssertNil(app.misplaced)
    }

    func testAnUpdateThatNeverComesIsForgotten() throws {
        let app = try make("Blood Drive.app", "1.0.0")
        try begin(app, to: "2.0.0")
        XCTAssertEqual(watch(), ["1.0.0"])
        XCTAssertEqual(Trial.takeNote(in: folder), "Blood Drive could not install version 2.0.0. You still have version 1.0.0.")
        XCTAssertNil(Trial.takeNote(in: folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Trial.place(folder).path))
    }

    func testAVersionThatDoesNotStartGoesBack() throws {
        let app = try make("Blood Drive.app", "1.0.0")
        try begin(app, to: "2.0.0")
        _ = try replace(app, with: "2.0.0")
        // Once to start the new one, and once the old one.
        XCTAssertEqual(watch(), ["2.0.0", "1.0.0"])
        XCTAssertTrue(Trial.isWhole(app.url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path).sorted(), ["Blood Drive.app", "d"])
    }

    func testADamagedCopyIsNotPutBack() throws {
        let app = try make("Blood Drive.app", "1.0.0")
        try begin(app, to: "2.0.0")
        _ = try replace(app, with: "2.0.0")
        try Data("changed".utf8).write(to: Trial.copy(folder).appendingPathComponent("Contents/Helpers/blood_drive"))
        XCTAssertEqual(watch(), ["2.0.0", "2.0.0"])
        XCTAssertTrue(try XCTUnwrap(Trial.takeNote(in: folder)).contains("could not be put back"))
    }

    func testOnlyOneWatcherAndNoOldTrial() throws {
        let app = try make("Blood Drive.app", "1.0.0")
        try begin(app, to: "2.0.0")
        let lock = try XCTUnwrap(Trial.Lock(folder))
        XCTAssertEqual(watch(), [])
        // While a watcher works, a start of the app leaves its files alone.
        Trial.resume(app, in: folder)
        XCTAssertNotNil(Trial.read(folder))
        lock.release()
        // The old version starts and nobody watches, so the update never came.
        Trial.resume(app, in: folder)
        XCTAssertNil(Trial.read(folder))
    }

    func testALinkOfSomebodyElseStays() throws {
        let app = try make("Blood Drive.app", "1.0.0"), files = FileManager.default
        let old = place.appendingPathComponent("old"), link = place.appendingPathComponent(".local/bin/blood-drive")
        try files.createDirectory(at: old.appendingPathComponent("Blood Drive.app/Contents/MacOS"), withIntermediateDirectories: true)
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: old.appendingPathComponent("Blood Drive.app/Contents/MacOS/blood_drive").path)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "/usr/bin/true")
        try XCTUnwrap(OldInstall(old, home: place)).replace(with: app, in: folder)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), "/usr/bin/true")
        XCTAssertFalse(files.fileExists(atPath: old.path))
        XCTAssertNil(OldInstall(old, home: place))
    }
}
