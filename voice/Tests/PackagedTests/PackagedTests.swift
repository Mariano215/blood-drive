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

    func testOnePartOfTheOldInstallIsEnough() throws {
        let files = FileManager.default, old = place.appendingPathComponent("old")
        func put(_ name: String) throws {
            let file = old.appendingPathComponent(name)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(atPath: "/usr/bin/true", toPath: file.path)
        }
        // Without the voice app.
        try put("Blood Drive.app/Contents/MacOS/blood_drive")
        XCTAssertNotNil(OldInstall(old, home: place))
        try files.removeItem(at: old)
        // The downloaded app went into the old folder and replaced the old one there. Only the old voice app is left.
        let app = try make("old/Blood Drive.app", "1.0.0")
        XCTAssertNil(OldInstall(old, home: place), "the downloaded app is no old install")
        try put("Blood Drive Voice.app/Contents/MacOS/BloodVoice")
        try put("blood-drive")
        let found = try XCTUnwrap(OldInstall(old, home: place))
        XCTAssertFalse(found.isRunning)
        try found.replace(with: app, in: folder)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: old.path), ["Blood Drive.app"])
        XCTAssertNotNil(OneApp(app.url), "the downloaded app is whole")
        XCTAssertNil(OldInstall(old, home: place))
    }

    func testTheEmptyOldFolderGoes() throws {
        let files = FileManager.default, old = place.appendingPathComponent("old"), app = try make("Blood Drive.app", "1.0.0")
        // Finder leaves the hidden file where it keeps how it shows a folder.
        for (extra, stays) in [([".DS_Store"], false), ([".DS_Store", "notes.txt"], true)] {
            let program = old.appendingPathComponent("Blood Drive.app/Contents/MacOS/blood_drive")
            try files.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(atPath: "/usr/bin/true", toPath: program.path)
            for name in extra { try Data("x".utf8).write(to: old.appendingPathComponent(name)) }
            try XCTUnwrap(OldInstall(old, home: place)).replace(with: app, in: folder)
            XCTAssertEqual(files.fileExists(atPath: old.path), stays)
            if stays { XCTAssertEqual(try files.contentsOfDirectory(atPath: old.path).sorted(), extra, "nothing of the person's is touched") }
        }
    }

    func testTheOldInstallStaysAnOfferUntilThePersonDecides() throws {
        let name = "local.blood-drive-test.\(UUID())", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        XCTAssertFalse(OldInstall.isKept(in: store))
        OldInstall.keep(in: store)
        XCTAssertTrue(OldInstall.isKept(in: store))
        // A test never sees the real one.
        XCTAssertNil(OldInstall.found)
    }

    // MARK: The command in Terminal

    func testTheCommandIsSetUpOnlyOnAClick() throws {
        let files = FileManager.default, home = place.appendingPathComponent("home"), app = try make("Blood Drive.app", "1.0.0")
        let link = home.appendingPathComponent(".local/bin/blood-drive"), settings = home.appendingPathComponent(".zshrc")
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        func text() -> String? { try? String(contentsOf: settings, encoding: .utf8) }
        let line = "# >>> Blood Drive >>>\nexport PATH=\"$HOME/.local/bin:$PATH\"\n# <<< Blood Drive <<<\n"
        try "alias a=b".write(to: settings, atomically: false, encoding: .utf8)
        let command = TerminalCommand(app, home: home, shell: "/bin/zsh")
        XCTAssertEqual(command.state, .missing)
        XCTAssertTrue(command.plan.contains("~/.zshrc") && command.plan.contains("~/.local/bin/blood-drive"))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home.path), [".zshrc"], "asking changes nothing")
        XCTAssertEqual(text(), "alias a=b")
        try command.setUp()
        XCTAssertEqual(command.state, .ready)
        XCTAssertEqual(text(), "alias a=b\n" + line)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), app.command.path)
        try command.setUp()
        XCTAssertEqual(text(), "alias a=b\n" + line, "one line is enough")
        // A link that leads nowhere, such as from an app in the Trash.
        try files.removeItem(at: link)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "/nowhere/blood-drive")
        XCTAssertEqual(command.state, .missing)
        XCTAssertFalse(command.plan.contains("~/.zshrc"))
        try command.setUp()
        XCTAssertEqual(command.state, .ready)
        // Files of somebody else stay.
        for make in [{ try "mine".write(to: link, atomically: false, encoding: .utf8) }, { try files.createSymbolicLink(atPath: link.path, withDestinationPath: "/usr/bin/true") }] {
            try files.removeItem(at: link)
            try make()
            XCTAssertEqual(command.state, .taken)
            XCTAssertThrowsError(try command.setUp())
        }
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), "/usr/bin/true")
        // Another shell keeps its own files.
        try files.removeItem(at: link)
        try files.removeItem(at: settings)
        let fish = TerminalCommand(app, home: home, shell: "/opt/homebrew/bin/fish")
        XCTAssertTrue(fish.plan.contains("not zsh"))
        try fish.setUp()
        XCTAssertEqual(fish.state, .ready)
        XCTAssertNil(text())
    }

    // MARK: The permission

    /// A background app of a few lines. The files in the test folder say what macOS allows and if it is busy.
    private func standIn() throws -> URL {
        let program = place.appendingPathComponent("blood_drive")
        try """
        #!/usr/bin/python3
        import os, socket, sys
        place, folder = "\(place.path)", "\(folder.path)"
        has = lambda name: os.path.exists(place + "/" + name)
        def note(name): open(place + "/" + name, "a").write(str(os.getpid()) + "\\n")
        if sys.argv[1] == "allowed":
            note("checks")
            sys.exit(not has("yes"))
        note("starts")
        server = socket.socket(socket.AF_UNIX)
        path = folder + "/control.sock"
        if os.path.exists(path): os.remove(path)
        server.bind(path)
        server.listen(5)
        while True:
            client = server.accept()[0]
            line = client.recv(4096)
            # Somebody only looked who serves.
            if not line:
                client.close()
                continue
            quits = b"quit_idle" in line and not has("busy")
            if b"quit_idle" in line: note("asked")
            client.sendall(b'{"id":1,"ok":true}\\n' if quits or b"ping" in line else b'{"id":1,"ok":false}\\n')
            client.close()
            if quits: sys.exit(0)
        """.write(to: program, atomically: true, encoding: .utf8)
        chmod(program.path, 0o755)
        return program
    }

    private func put(_ name: String) throws { try Data().write(to: place.appendingPathComponent(name)) }
    private func lines(_ name: String) -> [Substring] {
        ((try? String(contentsOf: place.appendingPathComponent(name), encoding: .utf8)) ?? "").split(separator: "\n")
    }

    /// Lets the main thread work until `done`.
    @MainActor private func until(_ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !done() {
            guard Date() < end else { return XCTFail("no \(what)") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    @MainActor private func pass(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor private func keep(_ ended: @escaping (Int32) -> Void = { _ in }) throws -> Keeper {
        var pace = Keeper.Pace()
        pace.fast = 0.1
        pace.retry = 0.1
        return Keeper(try standIn(), in: folder, pace: pace, ended: ended)
    }

    @MainActor func testTheBackgroundAppStartsAgainWithThePermission() throws {
        var heard: [Bool] = [], end: Int32?
        Access.listen(in: folder) { heard.append($0) }
        let keeper = try keep { end = $0 }
        keeper.start()
        until("checks") { lines("checks").count > 3 && Background.answers(in: folder) }
        XCTAssertEqual(lines("starts").count, 1)
        try put("busy")
        try put("yes")
        until("tries") { lines("asked").count > 2 }
        XCTAssertEqual(lines("starts").count, 1, "it was busy")
        try FileManager.default.removeItem(at: place.appendingPathComponent("busy"))
        until("new one") { lines("starts").count == 2 && Background.answers(in: folder) }
        let checks = lines("checks").count
        pass(1)
        XCTAssertEqual(lines("checks").count, checks, "nothing looks any more")
        XCTAssertEqual(lines("starts").count, 2)
        XCTAssertEqual(heard, [false, true])
        XCTAssertNil(end)
        keeper.stop()
        until("end") { end != nil }
    }

    @MainActor func testWithThePermissionItLooksOnce() throws {
        try put("yes")
        let keeper = try keep()
        keeper.start()
        until("check") { keeper.allowed == true && Background.answers(in: folder) }
        pass(0.5)
        XCTAssertEqual(lines("checks").count, 1)
        XCTAssertEqual(lines("starts").count, 1)
        // A question without a refusal changes nothing.
        Access.ask(in: folder)
        until("second check") { lines("checks").count == 2 }
        pass(0.5)
        XCTAssertEqual(lines("starts").count, 1)
        // macOS refused an app, but a new process may: the running one has an old answer.
        Access.ask(refused: true, in: folder)
        until("new one") { lines("starts").count == 2 }
        keeper.stop()
        pass(0.3)
    }

    /// An app of two small programs: the launcher keeps the background app, which answers on the socket. Both are of this app only.
    private func living(_ name: String, _ folder: URL) throws -> (OneApp, Process) {
        let app = place.appendingPathComponent(name)
        for (file, source) in [("MacOS/Blood Drive", "launcher"), ("Helpers/blood_drive", "background")] {
            let to = app.appendingPathComponent("Contents/\(file)")
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let code = place.appendingPathComponent("\(source).c")
            try (source == "launcher" ? Self.launcher : Self.background).write(to: code, atomically: true, encoding: .utf8)
            let cc = Process()
            cc.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
            cc.arguments = ["-o", to.path, code.path]
            try cc.run()
            cc.waitUntilExit()
            XCTAssertEqual(cc.terminationStatus, 0)
        }
        let one = try XCTUnwrap(OneApp(app)), process = Process()
        process.executableURL = one.launcher
        process.arguments = [one.background.path, folder.appendingPathComponent("control.sock").path, place.appendingPathComponent("busy").path]
        try process.run()
        // Only what this test started.
        addTeardownBlock { Background.running([app]).forEach { kill($0, SIGKILL) } }
        return (one, process)
    }

    private static let launcher = """
        #include <unistd.h>
        #include <sys/wait.h>
        int main(int n, char **a) { if (!fork()) { execv(a[1], a + 1); _exit(1); } int s; wait(&s); return 0; }
        """
    private static let background = """
        #include <string.h>
        #include <unistd.h>
        #include <sys/socket.h>
        #include <sys/un.h>
        int main(int n, char **a) {
            struct sockaddr_un at = {.sun_family = AF_UNIX};
            strcpy(at.sun_path, a[1]);
            int s = socket(AF_UNIX, SOCK_STREAM, 0);
            unlink(a[1]);
            if (bind(s, (void *)&at, sizeof at) || listen(s, 5)) return 1;
            alarm(60);
            for (;;) {
                char line[4096] = "";
                int c = accept(s, 0, 0);
                if (read(c, line, 4095) > 0) {
                    int idle = strstr(line, "quit_idle") != 0, no = idle && !access(a[2], F_OK), end = !no && strstr(line, "quit");
                    const char *r = no ? "{\\"id\\":1,\\"ok\\":false}\\n" : "{\\"id\\":1,\\"ok\\":true}\\n";
                    write(c, r, strlen(r));
                    if (end) return 0;
                }
                close(c);
            }
        }
        """

    func testQuitEndsTheWholeAppAndNothingElse() throws {
        let otherFolder = place.appendingPathComponent("e")
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        let (one, launcher) = try living("Blood Drive.app", folder), (other, otherLauncher) = try living("Other/Blood Drive.app", otherFolder)
        XCTAssertTrue(Background.wait(10) { Background.answers(in: folder) && Background.answers(in: otherFolder) })
        try put("busy")
        var questions = 0
        XCTAssertFalse(try Background.quit(one, in: folder) { questions += 1; return false })
        XCTAssertTrue(launcher.isRunning && Background.answers(in: folder), "the person said no")
        XCTAssertTrue(try Background.quit(one, in: folder) { questions += 1; return true })
        XCTAssertEqual(questions, 2)
        XCTAssertEqual(Background.running([one.url]), [])
        XCTAssertFalse(Background.answers(in: folder))
        XCTAssertTrue(otherLauncher.isRunning && Background.answers(in: otherFolder), "another copy goes on")
        // Its own parts are gone, and the folder is served by the other copy now.
        XCTAssertTrue(try Background.quit(one, in: otherFolder) { XCTFail("asked for another copy"); return false })
        XCTAssertTrue(otherLauncher.isRunning && Background.answers(in: otherFolder))
        XCTAssertEqual(Background.running([other.url]).count, 2)
    }

    @MainActor func testAQuitIsNotARestart() throws {
        var end: Int32?
        let keeper = try keep { end = $0 }
        keeper.start()
        until("start") { Background.answers(in: folder) }
        XCTAssertTrue(Background.quitIdle(in: folder))
        until("end") { end == 0 }
        let checks = lines("checks").count
        try put("yes")
        pass(0.5)
        XCTAssertEqual(lines("starts").count, 1)
        XCTAssertLessThanOrEqual(lines("checks").count, checks + 1)
    }
}
