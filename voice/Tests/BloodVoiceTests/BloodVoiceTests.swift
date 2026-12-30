import AudioCommon
import AVFoundation
import AppKit
import XCTest
@testable import BloodVoice

final class BloodVoiceTests: XCTestCase {
    func testClausesStartEarlyAndKeepNumbersWhole() {
        var c = Clauses()
        var out: [String] = []
        for token in ["Sure", ", it", " is 3", ".5 today", ". The next", " one, is", " later."] { out += c.add(token) }
        XCTAssertEqual(out, ["Sure,", "it is 3.5 today."])
        XCTAssertEqual(c.finish(), "The next one, is later.")
    }

    func testSettingsRoundTripAndRejectBadValues() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var s = Settings()
        XCTAssertEqual(Settings.load(from: file), s)
        try #"{"later":[1],"speed":9,"llm":"","fang":"maybe"}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(Settings.load(from: file), s, "bad values mean the default")
        for (name, value) in [("mode", "gemini"), ("llm", "other"), ("speed", "1.2"), ("fang", "off"), ("mic-sounds", "off")] {
            try s.set(name, value)
            try Settings.save(name, value, to: file)
        }
        XCTAssertEqual(Settings.load(from: file), s)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(raw["fang"] as? Bool, false)
        XCTAssertEqual(raw["mic_sounds"] as? Bool, false)
        XCTAssertEqual(raw["later"] as? [Int], [1], "keys of other parts stay")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertThrowsError(try s.set("mode", "loud"))
        XCTAssertThrowsError(try s.set("key", "x"))
    }

    func testAnotherServiceStopsWithAMessage() throws {
        var s = Settings()
        XCTAssertNoThrow(try s.checkProvider())
        try s.set("llm-provider", "anthropic")
        XCTAssertThrowsError(try s.checkProvider())
    }

    /// Draws the window without showing it: BLOOD_VOICE_PICTURES=FOLDER swift test --filter testDrawWindow
    @MainActor func testDrawWindow() async throws {
        guard let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"] else { throw XCTSkip("no folder given") }
        for mode in Settings.Mode.allCases {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                let model = SettingsModel()
                await model.refresh()
                model.settings.mode = mode
                let window = SettingsWindow.make(model, page: mode == .text ? .safety : mode == .gemini ? .reports : .talk)
                window.appearance = NSAppearance(named: look)
                if mode == .local { (model.hasOld, model.commandState) = (true, .missing) }
                if mode == .gemini {
                    model.reports = Reports(
                        actions: [.init(id: 0, when: "Dec 29, 2026 at 9:12 AM", what: "Press Send in Mail", result: "You said no"),
                                  .init(id: 1, when: "Dec 29, 2026 at 9:11 AM", what: "Press Save in Notes", result: "Done, you said yes")],
                        talks: [.init(id: "a", when: "Dec 29, 2026 at 9:10 AM", how: "Voice on this Mac", cost: "$0.00"),
                                .init(id: "b", when: "Dec 29, 2026 at 9:00 AM", how: "Gemini voice", cost: "$0.1425 estimated")],
                        days: [.init(id: "2026-12-29", what: "google, gemini-live-duplex-1: connected 1 min 35 s, also in silence"),
                               .init(id: "2026-12-28", what: "Nothing reported"), .init(id: "2026-12-27", what: "Not recorded")])
                }
                if mode == .text { // The other page looks the same in each mode.
                    model.blocked = ["com.apple.Notes", "/opt/tool"]
                    model.allowed = ["com.apple.calculator"]
                }
                try await Task.sleep(for: .milliseconds(400))
                model.settings.mode = mode
                model.newer = Updates.Version("0.2.0")
                try await Task.sleep(for: .milliseconds(200))
                let view = try XCTUnwrap(window.contentView?.superview)
                view.layoutSubtreeIfNeeded()
                let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: picture)
                try XCTUnwrap(picture.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(mode.rawValue)-\(look == .aqua ? "light" : "dark").png"))
                if mode == .text {
                    let updates = SettingsWindow.make(model, page: .updates)
                    updates.appearance = NSAppearance(named: look)
                    model.newer = Updates.Version("0.2.0")
                    try await Task.sleep(for: .milliseconds(300))
                    let view = try XCTUnwrap(updates.contentView?.superview), picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: picture)
                    try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/updates-\(look == .aqua ? "light" : "dark").png"))
                }
            }
        }
    }

    /// Uses the real speaker at volume 0.
    func testSpeakerFinishesAtEverySpeed() async throws {
        let tone = (0..<speakerRate).map { sin(Float($0) / 9) * 0.3 }
        for speed in [0.7, 1, 1.5] {
            let audio = LiveAudio(speed: speed)
            try audio.startSpeaker(volume: 0)
            let began = now()
            audio.play(tone)
            await audio.finish()
            let took = now() - began
            XCTAssertEqual(took, 1.1 / speed, accuracy: 0.4)
            // Stop in the middle must end the wait too.
            audio.play(tone + tone + tone)
            let waiting = Task { await withTaskCancellationHandler { await audio.finish() } onCancel: { audio.flush() } }
            try await Task.sleep(for: .milliseconds(300))
            let stopped = now()
            waiting.cancel()
            await waiting.value
            XCTAssertLessThan(now() - stopped, 0.3)
            audio.stop()
        }
    }

    /// Plays sound: BLOOD_VOICE_SOUND=1 swift test --filter testSamples, or =silent
    @MainActor func testSamples() async throws {
        guard ProcessInfo.processInfo.environment["BLOOD_VOICE_SOUND"] != nil else { throw XCTSkip("not asked for") }
        let model = SettingsModel()
        model.volume = ProcessInfo.processInfo.environment["BLOOD_VOICE_SOUND"] == "silent" ? 0 : 1
        func play(_ voice: String, _ speed: Double, stopAfter: Double? = nil) async throws -> Double {
            model.settings = Settings()
            model.settings.localVoice = voice
            model.settings.localSpeed = speed
            let asked = now()
            model.playSample()
            while model.sample == .loading { try await Task.sleep(for: .milliseconds(5)) }
            let began = now()
            if let stopAfter { try await Task.sleep(for: .seconds(stopAfter)); model.playSample() }
            while model.sample != .none { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(model.note, "")
            log(String(format: "RESULT %@ %.1fx: loaded in %.1f s, played for %.2f s%@", voice, speed, began - asked, now() - began, stopAfter == nil ? "" : " (stopped)"))
            return now() - began
        }
        for voice in ["alba", "am_michael", "bf_emma"] {
            let slow = try await play(voice, 0.7), normal = try await play(voice, 1), fast = try await play(voice, 1.5)
            XCTAssertGreaterThan(slow, normal * 1.15)
            XCTAssertLessThan(fast, normal * 0.9)
        }
        for voice in ["alba", "am_michael"] {
            let cut = try await play(voice, 1, stopAfter: 1)
            XCTAssertLessThan(cut, 1.8)
        }
    }

    func testShortcutsAreReadAndUnsafeOnesRefused() throws {
        XCTAssertEqual(Shortcut.standard.symbols, "⌃⌥Esc")
        XCTAssertEqual(Shortcut("option+Control+escape"), Shortcut.standard)
        XCTAssertEqual(Shortcut(code: 53, flags: [.control, .option]), Shortcut.standard)
        XCTAssertEqual(Shortcut("f5")?.symbols, "F5")
        for bad in ["a", "shift+a", "escape", "f", "control+", "control+control+a", "hyper+a", ""] { XCTAssertNil(Shortcut(bad), bad) }
    }

    @MainActor func testHotKeyCanBeTakenAndGivenBack() throws {
        let one = HotKey(), key = try XCTUnwrap(Shortcut("control+option+shift+command+f12"))
        for _ in 0..<2 { try one.register(key); one.unregister() }
    }

    /// Renders to memory, so it uses no microphone and no speaker.
    func testTheSoundStartsAgainAfterADeviceChange() throws {
        let audio = LiveAudio()
        try audio.engine.enableManualRenderingMode(.offline, format: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, maximumFrameCount: 4096)
        try audio.startSpeaker()
        func change() {
            audio.engine.stop()
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
        }
        func runs(within seconds: Double) -> Bool {
            let end = now() + seconds
            while now() < end { if audio.engine.isRunning { return true }; usleep(10_000) }
            return false
        }
        change()
        XCTAssertTrue(runs(within: 2))
        change()
        XCTAssertTrue(runs(within: 2))
        XCTAssertFalse(audio.hears)
        // After Stop, nothing may turn it on again.
        audio.stop()
        change()
        XCTAssertFalse(runs(within: 1))
    }

    /// A Bluetooth speaker came back during a talk that began on the built-in speaker, and the rule for it did not start.
    func testTheRuleForBluetoothFollowsTheSpeaker() {
        final class Switching: Speaker {
            var playsLate = false
            func play(_ samples: [Float]) {}
            func flush() {}
            func hold() {}
            func release() {}
            func playing(within seconds: Double) -> Bool { true }
        }
        let deaf = DeafWhileTalking(), speaker = Switching()
        var ended = 0
        deaf.ended = { ended += 1 }
        XCTAssertFalse(deaf.follow(speaker))
        XCTAssertEqual(deaf.pass([0.5], speaker), [0.5])
        speaker.playsLate = true
        XCTAssertTrue(deaf.follow(speaker), "it starts when the Bluetooth speaker comes")
        XCTAssertFalse(deaf.follow(speaker), "but only once")
        XCTAssertEqual(deaf.pass([0.5], speaker), [0])
        speaker.playsLate = false
        XCTAssertFalse(deaf.follow(speaker))
        XCTAssertEqual(deaf.pass([0.5], speaker), [0.5])
        XCTAssertEqual(ended, 1)
    }

    func testTheNoticeIsSaidOnceForEachSpeaker() throws {
        final class Named: Speaker {
            let device: String
            init(_ device: String) { self.device = device }
            func play(_ samples: [Float]) {}
            func flush() {}
            func hold() {}
            func release() {}
            func playing(within seconds: Double) -> Bool { false }
        }
        let name = "blood-voice-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertFalse(DeafWhileTalking.told(Named("speaker"), in: store))
        DeafWhileTalking.tell(Named("speaker"), in: store)
        DeafWhileTalking.tell(Named("speaker"), in: store)
        // As after a new start of the app.
        let later = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertTrue(DeafWhileTalking.told(Named("speaker"), in: later))
        XCTAssertFalse(DeafWhileTalking.told(Named("airpods"), in: later))
        XCTAssertEqual(later.stringArray(forKey: "toldSpeakers"), ["speaker"])
    }

    /// Without the internet, each start waited almost two minutes for each speech model.
    func testSavedModelsNeedNoInternet() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID())")
        setenv("QWEN3_CACHE_DIR", folder.path, 1)
        defer { unsetenv("QWEN3_CACHE_DIR"); try? FileManager.default.removeItem(at: folder) }
        struct NoInternet: Error {}
        var calls: [String] = []
        var internet = false, files = false
        func load(_ options: DownloadOptions, _ offline: Bool) throws -> Int {
            calls.append(offline ? "saved" : options.retryDelaysSeconds == [] ? "once" : "patient")
            XCTAssertEqual(ProcessInfo.processInfo.environment["HF_ENDPOINT"] != nil, offline)
            if offline ? files : internet { files = true; return 1 }
            if !offline { options.onRetry?(DownloadRetryEvent(modelId: "a/b", attempt: 1, maxAttempts: 1, error: NoInternet(), retryInSeconds: nil)) }
            throw NoInternet()
        }
        do { _ = try await Saved.load("a/b", load); XCTFail("nothing is there") } catch is NoInternet {}
        XCTAssertEqual(calls, ["once", "saved", "patient"])
        calls = []; files = true
        _ = try await Saved.load("a/b", load)
        XCTAssertEqual(calls, ["once", "saved"], "files from an older version, without the internet")
        calls = []; internet = true
        _ = try await Saved.load("a/b", load)
        XCTAssertEqual(calls, ["once"])
        calls = []
        _ = try await Saved.load("a/b", load)
        XCTAssertEqual(calls, ["saved"], "complete, so it asks nobody")
        calls = []; files = false
        _ = try await Saved.load("a/b", load)
        XCTAssertEqual(calls, ["saved", "once"], "damaged, so it downloads again")
    }

    func testAnEmptyAnswerAfterAnActionIsNotSilent() {
        XCTAssertEqual(Chat.spoken("opened Calculator"), "Done.")
        XCTAssertEqual(Chat.spoken("pressed 4 buttons. Calculator now shows 25"), "Done.")
        for bad in ["error: no such tool", "refused: the user took it back.", "stopped after 1 of 4 presses"] {
            XCTAssertEqual(Chat.spoken(bad), "Sorry, that didn't work.")
        }
    }

    func testTheHeartbeats() throws {
        for sound in [Chime.on, Chime.off] {
            XCTAssertLessThan(Double(sound.count) / Chime.rate, 0.5)
            XCTAssertLessThan(sound.map(abs).max()!, 0.81)
            XCTAssertEqual(sound.last, 0)
            XCTAssertEqual(try AVAudioPlayer(data: Chime.wav(sound)).duration, 0.45, accuracy: 0.01)
        }
        if let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_CHIMES"] {
            try Chime.wav(Chime.on).write(to: URL(fileURLWithPath: folder + "/on.wav"))
            try Chime.wav(Chime.off).write(to: URL(fileURLWithPath: folder + "/off.wav"))
        }
    }

    /// Needs the speech models: BLOOD_VOICE_SPEECH=1. The microphone can hear the heartbeat, also with an echo.
    func testTheHeartbeatIsNotSpeech() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_SPEECH"] == "1", "Needs BLOOD_VOICE_SPEECH=1")
        let (speech, _) = try await LocalModels.shared.load(Settings())
        for sound in [Chime.on, Chime.off] {
            for level: Float in [1, 0.3, 0.05] {
                // From 48 to 16 kHz.
                let heard = stride(from: 0, to: sound.count - 2, by: 3).map { level * (sound[$0] + sound[$0 + 1] + sound[$0 + 2]) / 3 }
                let session = try speech.recognizer.createSession()
                let quiet = [Float](repeating: 0, count: micRate)
                let parts = try session.pushAudio(quiet + heard + quiet) + session.finalize()
                XCTAssertEqual(withoutFiller(parts.map(\.text).joined(separator: " ")), "", "level \(level)")
            }
        }
    }

    @MainActor
    func testTheSettingsWindowIsInTheMiddleOfTheScreen() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        for page in SettingsPages.Page.allCases {
            let window = SettingsWindow.make(SettingsModel(), page: page)
            XCTAssertGreaterThan(window.frame.width, 300)
            XCTAssertGreaterThan(window.frame.height, 150)
            XCTAssertEqual(window.frame.midX, screen.midX, accuracy: 2)
            XCTAssertTrue(screen.contains(window.frame), "\(window.frame) in \(screen)")
        }
    }

    @MainActor func testTheFrontWindowCanStartATalk() throws {
        final class Clicks: NSObject {
            var got: [String] = []
            @objc func flip() { got.append("flip") }
            @objc func settings() { got.append("settings") }
            @objc func update() { got.append("update") }
            @objc func replace() { got.append("replace") }
            @objc func keep() { got.append("keep") }
        }
        _ = NSApplication.shared
        let clicks = Clicks(), front = FrontWindow(clicks, startStop: #selector(Clicks.flip), settings: #selector(Clicks.settings), update: #selector(Clicks.update), replace: #selector(Clicks.replace), keep: #selector(Clicks.keep))
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let all = views(try XCTUnwrap(front.window.contentView)), buttons = all.compactMap { $0 as? NSButton }
        for state in [VoiceApp.State.off, .starting, .on] {
            for (loading, newer) in [(false, nil), (true, Updates.Version("0.2.0"))] {
                let words = VoiceApp.words(state, Settings(), loading: loading)
                front.show(words.note, words.button, words.canPress, listens: state == .on, update: newer, old: loading)
                XCTAssertEqual(all.contains { !$0.isHiddenOrHasHiddenAncestor && ($0 as? NSTextField)?.stringValue == OldOffer.text }, loading, "it stays until the person decides")
                let shown = all.filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { $0 as? NSTextField }.map(\.stringValue)
                XCTAssertEqual(shown.contains("Version 0.2.0 is available"), newer != nil)
                XCTAssertEqual(shown.contains(FrontWindow.staysOn), state == .on)
                XCTAssertEqual(shown.contains(FrontWindow.goesOn), state != .on)
                front.window.layoutIfNeeded()
                XCTAssertTrue(buttons.contains { $0.title == words.button && $0.isEnabled }, words.button)
                for label in all.compactMap({ $0 as? NSTextField }) { XCTAssertLessThanOrEqual(label.frame.maxX, front.window.frame.width, label.stringValue) }
            }
        }
        buttons.forEach { $0.performClick(nil) }
        XCTAssertEqual(clicks.got.sorted(), ["flip", "keep", "replace", "settings", "update"])
        if let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"], let view = front.window.contentView?.superview {
            let words = VoiceApp.words(.on, Settings())
            front.show(words.note, words.button, words.canPress, listens: true, update: Updates.Version("0.2.0"), old: true)
            let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/front.png"))
        }
    }

    func testMenuSaysWhenTheMicrophoneIsOn() throws {
        var s = Settings()
        XCTAssertEqual(VoiceApp.words(.off, s).note, "Microphone is off")
        XCTAssertEqual(VoiceApp.words(.on, s).note, "Microphone is on, nothing leaves this Mac")
        XCTAssertTrue(VoiceApp.words(.on, s).button.contains("⌃⌥Esc"))
        XCTAssertEqual(VoiceApp.words(.on, s, loading: true).note, "Microphone is on, but the AI model is still loading…")
        s.mode = .gemini
        XCTAssertEqual(VoiceApp.words(.on, s).note, "Microphone is on, Google hears you")
        s.mode = .text
        XCTAssertFalse(VoiceApp.words(.off, s).canPress)
    }

    func testADamagedSettingsFileIsNeverReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try makePrivateFolder(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        XCTAssertEqual(AppRules.blocked(in: file), [])
        XCTAssertEqual(Settings.recordRule(in: file), .days30)
        // The path does not count when there is an identifier, because macOS can run the app from another folder.
        XCTAssertEqual(AppRules.id(of: URL(fileURLWithPath: "/System/Applications/Notes.app")), "com.apple.Notes")
        XCTAssertEqual(AppRules.id(of: URL(fileURLWithPath: "/nowhere/Tool.app")), "/nowhere/Tool.app")
        try AppRules.setBlocked(["com.apple.Notes"], in: file)
        try Settings.save("fang", "off", to: file)
        XCTAssertEqual(AppRules.blocked(in: file), ["com.apple.Notes"])
        for (text, readable) in [("{\"blocked_apps\": [\"a\"", false), ("[]", false), (#"{"blocked_apps":"a","keep_records":"x"}"#, true)] {
            try text.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertNil(AppRules.blocked(in: file))
            XCTAssertNil(Settings.recordRule(in: file))
            if !readable {
                XCTAssertThrowsError(try Settings.save("fang", "on", to: file))
                XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
            }
        }
    }

    func testOldRecordsAreDropped() throws {
        let real = Usage.file
        Usage.file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: Usage.file); Usage.file = real }
        let new = #"{"at":"2026-12-20T10:00:00Z"}"#
        try "{\"at\":\"2026-11-01T10:00:00Z\"}\nbad\n\(new)\n".write(to: Usage.file, atomically: true, encoding: .utf8)
        Usage.prune(ISO8601DateFormatter().date(from: "2026-12-29T10:00:00Z")!)
        XCTAssertEqual(try String(contentsOf: Usage.file, encoding: .utf8), new + "\n")
        Usage.tidy(nil)
        Usage.tidy(.forever)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Usage.file.path))
        Usage.tidy(.off)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Usage.file.path))
        try? FileManager.default.removeItem(atPath: Usage.file.path + ".lock")
    }

    /// The replies are examples from the background app.
    func testReportsAreReadAndNeverPromiseTooMuch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try makePrivateFolder(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let usage = folder.appendingPathComponent("usage.jsonl")
        try (#"{"at":"2026-12-29T14:00:00Z","mode":"gemini","session":"abc"}"# + "\n" + #"{"at":"2026-12-29T14:05:00Z","mode":"local","session":"nobody"}"# + "\n")
            .write(to: usage, atomically: true, encoding: .utf8)
        let path = try standIn(connections: 1, forever: true) { request in
            if request.contains("ping") { return #"{"id":0,"ok":true,"features":["apps","reports","session"]}"# }
            if request.contains("actions") { return #"{"id":1,"ok":true,"report":{"records":"30_days","actions":[{"at":"2026-12-29T14:12:27.779938Z","session":"abc","app":"Fake","action":"press","names":["Save"],"done":1,"app_answer":"yes","code":"ok"},{"at":"2026-12-29T14:12:27.780271Z","app":"Fake","action":"press","names":["Send"],"done":0,"action_answer":"no","code":"declined"}]}}"# }
            if request.contains("nobody") { return #"{"id":3,"ok":true,"report":{"records":"30_days","receipt":{"session":"nobody","recorded":false,"cost":"not recorded"}}}"# }
            if request.contains("abc") { return #"{"id":2,"ok":true,"report":{"records":"30_days","receipt":{"session":"abc","recorded":true,"seconds":95,"cost":"$0.1425 estimated"}}}"# }
            return #"{"id":9,"ok":true,"report":{"records":"30_days","warning":"w","days":[{"day":"2026-12-27","state":"not_recorded","services":[]},{"day":"2026-12-28","state":"none_reported","services":[]},{"day":"2026-12-29","state":"sent","services":[{"provider":"google","model":"g","connected_seconds":95}]}]}}"#
        }
        let reports = try Reports.load(from: path, usage: usage)
        XCTAssertEqual(reports.actions.map(\.what), ["Press Send in Fake", "Press Save in Fake"])
        XCTAssertEqual(reports.actions.map(\.result), ["You said no", "Done, you said yes"])
        XCTAssertEqual(reports.talks.map(\.how), ["Voice on this Mac", "Gemini voice"])
        XCTAssertEqual(reports.talks.map(\.cost), ["Not recorded", "$0.1425 estimated"])
        XCTAssertEqual(reports.days.map(\.what), ["google, g: connected 1 min 35 s, also in silence", "Nothing reported", "Not recorded"])
        XCTAssertEqual(reports.warning, "w")
    }

    /// Needs the simulated background app: BLOOD_VOICE_FAKE_APP=FOLDER-WITH-ITS-SOCKET swift test --filter testReportsFromTheApp
    func testReportsFromTheApp() throws {
        guard let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_FAKE_APP"] else { throw XCTSkip("no app given") }
        let path = folder + "/control.sock", id = "talk-\(UUID().uuidString.prefix(6))"
        let usage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: usage) }
        try "{\"at\":\"2026-12-29T14:00:00Z\",\"mode\":\"local\",\"session\":\"\(id)\"}\n".write(to: usage, atomically: true, encoding: .utf8)
        XCTAssertEqual(try Reports.features(LineSocket(path: path)), ["apps", "reports", "session"])
        let control = try SocketControl(path: path, target: { 1 })
        control.session = id
        let pressed = control.press(["5"])
        let meter = try XCTUnwrap(Meter(path: path))
        let ended = expectation(description: "no limit"); ended.isInverted = true
        meter.record(provider: "local", model: "m", session: id, counting: "change", units: ["input_text": 5]) { _ in ended.fulfill() }
        meter.record(model: "gemini-live-duplex-1", session: "g", counting: "total", units: ["audio_seconds": 95]) { _ in ended.fulfill() }
        wait(for: [ended], timeout: 1)
        let reports = try Reports.load(from: path, usage: usage)
        print("RESULT \(pressed)\nRESULT \(reports)\nRESULT allowed \(AppRules.allowed(in: URL(fileURLWithPath: folder)))")
        XCTAssertEqual(reports.talks.map(\.cost), ["$0.00"])
        XCTAssertFalse(reports.actions.isEmpty)
        XCTAssertFalse(reports.days.isEmpty)
    }

    func testASessionGoesOnlyToAnAppThatTakesIt() throws {
        for new in [true, false] {
            let lock = NSLock()
            var seen: [String] = []
            let path = try standIn(connections: 2, forever: true) { request in
                lock.withLock { seen.append(request) }
                return request.contains("ping") ? (new ? #"{"ok":true,"features":["session"]}"# : #"{"ok":true}"#) : #"{"ok":true}"#
            }
            let control = try SocketControl(path: path)
            control.session = "abc"
            _ = control.open("Notes")
            _ = control.open("Notes")
            let opens = lock.withLock { seen.filter { $0.contains("open") } }
            XCTAssertEqual(opens.map { $0.contains("abc") }, [new, new])
            XCTAssertEqual(lock.withLock { seen.count }, 3, "it asks once what the app can do")
        }
    }

    func testOnlyModelsThatCanActAreOffered() {
        XCTAssertEqual(Chat.usable([["name": "b", "capabilities": ["tools"]], ["name": "a"], ["name": "c", "capabilities": ["completion"]],
                                    ["name": "d:cloud"], ["name": "e", "remote_model": "x"]]), ["a", "b"])
    }

    func testButtonNamesFromObjectAndText() {
        XCTAssertEqual(buttonNames(["names": ["5", "Add"]]), ["5", "Add"])
        XCTAssertEqual(buttonNames("{\"names\":[5,\"Add\"]}"), ["5", "Add"])
        XCTAssertEqual(buttonNames(["names": [5, "x", "Seven", "="]]), ["5", "Multiply", "7", "Equals"])
        XCTAssertEqual(buttonNames(nil), [])
    }

    func testPressesNeedTheUsersOwnWords() {
        XCTAssertTrue(asksForCalculator("Work out 5 times 8 in the calculator"))
        XCTAssertFalse(asksForCalculator("Can you explain how the tides work?"))
    }

    func testMeterUnits() {
        XCTAssertEqual(Meter.units(["total_audio_seconds": 41.2, "other": 5]), ["audio_seconds": 42])
        // From a real reply.
        XCTAssertEqual(Meter.units(["total_audio_seconds": 30, "total_cached_tokens": 495, "total_input_tokens": 6805,
                                    "total_output_tokens": 283, "total_thought_tokens": 452]),
                       ["audio_seconds": 30, "input_text": 6310, "cached_text": 495, "output_text": 735])
    }

    func testPracticeNeverClaimsAPress() {
        XCTAssertTrue(PracticeControl().press(["5"]).hasPrefix("practice mode: nothing was pressed"))
        XCTAssertTrue(PracticeControl().open("Mail").hasPrefix(PracticeControl.mark))
        XCTAssertEqual(Settings().actions, .calculator)
    }

    /// Needs the speech models: BLOOD_VOICE_SPEECH=1. The second talk must not load anything.
    func testTheSpeechModelsStayInMemory() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_SPEECH"] == "1", "Needs BLOOD_VOICE_SPEECH=1")
        var settings = Settings()
        settings.localVoice = "bf_alice"
        // As when somebody clicks during the first load.
        let start = now()
        async let first = LocalModels.shared.load(settings)
        async let click = LocalModels.shared.load(settings)
        let (a, b) = try await (first, click)
        XCTAssertTrue(a.0.recognizer === b.0.recognizer)
        let loaded = now()
        settings.localVoice = "am_michael"
        let c = try await LocalModels.shared.load(settings)
        XCTAssertTrue(a.0.recognizer === c.0.recognizer)
        print("RESULT first \(loaded - start) s, later \(now() - loaded) s")
        XCTAssertLessThan(now() - loaded, 0.1)
    }

    /// Needs Ollama, like the test below.
    func testWhatItSaysInPracticeAndWithoutTheApp() async throws {
        guard let model = ProcessInfo.processInfo.environment["BLOOD_VOICE_MODEL"] else { throw XCTSkip("no model given") }
        for control in [PracticeControl(), NoControl()] as [Control] {
            for text in ["open calculator and type five times five", "open up the calculator and type in five x five", "press seven plus two in calculator", "open calculator", "can you open mail"] {
                var said = "", ran: [String] = []
                let chat = Chat(model: model, mode: .local)
                _ = try await chat.reply(to: text, say: { said += $0 }, act: { ran.append($0); return runTool($0, $1, said: $2, control: control) })
                print("RESULT \(type(of: control)) \(text) \(ran): \(said)")
                XCTAssertFalse(ran.isEmpty, text)
                if control is PracticeControl { XCTAssertTrue(said.hasSuffix(PracticeControl.spoken), said) }
                XCTAssertFalse(["twenty", "25", "nine", " 9"].contains { said.contains($0) }, said)
            }
        }
    }

    func testOpenNeedsTheUsersOwnWords() throws {
        XCTAssertFalse(asksToOpen("what is a calculator"))
        XCTAssertTrue(runTool("open_app", ["app": "Mail"], said: "how do tides work", control: PracticeControl()).hasPrefix("refused"))
    }

    func testAppNamesFollowTheUsersWords() {
        let apps = ["Calculator", "Chrome Remote Desktop", "Google Chrome", "Mail", "Microsoft Excel", "Microsoft Word", "Numbers", "TextEdit"]
        func match(_ asked: String, _ said: String) -> Apps.Match { Apps.match(asked, said: said, installed: apps) }
        XCTAssertEqual(match("Chrome", "open chrome"), .one("Google Chrome"))
        XCTAssertEqual(match("calculator", "open up the calculator and enter these numbers"), .one("Calculator"))
        XCTAssertEqual(match("TextEdit", "open text edit"), .one("TextEdit"))
        XCTAssertEqual(match("Microsoft Word", "open microsoft"), .several(["Microsoft Excel", "Microsoft Word"]))
        XCTAssertEqual(match("Mail", "open up the calculator"), .none)
        XCTAssertEqual(match("Photoshop", "open photoshop"), .none)
        XCTAssertEqual(match("Chrome", "open mail no wait chrome"), .one("Google Chrome"))
        XCTAssertEqual(match("Mail", "open mail no wait chrome"), .none)
        XCTAssertEqual(match("Mail", "open mail, actually do it quickly"), .one("Mail"))
    }

    func testOpenGoesOverTheSocket() throws {
        var seen = ""
        let path = try standIn(connections: 1) { seen = $0; return #"{"id":1,"ok":true,"pid":123}"# }
        let control = try SocketControl(path: path, target: { 1 })
        XCTAssertEqual(control.open("Calculator"), "Calculator is open and in front")
        XCTAssertTrue(seen.contains(#""op":"open""#) && seen.contains(#""app":"Calculator""#), seen)
    }

    func testFillerIsDroppedButWordsStay() {
        XCTAssertEqual(withoutFiller("um, open uh the calculator"), "open the calculator")
        XCTAssertEqual(withoutFiller("Um. Uh-huh, mm"), "")
        XCTAssertEqual(withoutFiller("it looks like 5 mm"), "it looks like 5 mm")
        XCTAssertEqual(withoutFiller("no"), "no")
    }

    func testCorrectionsUseOnlyTheUsersWords() {
        XCTAssertEqual(checkedCorrection("Press five.", of: "press six no five"), "press five")
        XCTAssertEqual(checkedCorrection("press seven", of: "press six no five"), "press six no five")
        XCTAssertEqual(checkedCorrection("", of: "press six no five"), "press six no five")
    }

    func testTakenBackRequestsNeverRun() {
        XCTAssertTrue(tookItBack("Open Mail, um, never mind."))
        XCTAssertFalse(tookItBack("never mind the noise, open Mail"))
        let control = PracticeControl()
        XCTAssertTrue(runTool("press_buttons", ["names": ["5"]], said: "press five, no, forget it", control: control).hasPrefix("refused"))
        XCTAssertTrue(runTool("press_buttons", ["names": ["6", "no", "7"]], said: "press six no seven", control: control).hasPrefix("error: nothing was pressed"))
        XCTAssertTrue(runTool("press_buttons", ["names": ["7", "Divide", "Subtract", "1"]], said: "press seven", control: control).hasPrefix("error: nothing was pressed"))
        XCTAssertEqual(control.pressed, [])
    }

    func testItsOwnVoiceIsNotTheUser() {
        let said = "The result is twenty-five."
        for echo in ["the result", "result is", "the result is 25", "sult is twenty five", "is twenty"] { XCTAssertTrue(Echo.matches(echo, said), echo) }
        let tides = "Tides are primarily caused by the gravitational pull of the Moon and the Sun on Earth's oceans. High tides come twice a day."
        for echo in ["tides are primarily caused", "tides are primary caused", "caused by the gravitation pull of the moon", "pull of the moon and the son on earths oceans high"] { XCTAssertTrue(Echo.matches(echo, tides), echo) }
        for user in ["stop", "the result stop", "is twenty stop", "stop that", "no", "what is the result of six times six", "the result is wrong",
                     "press five times six", "wait", "okay"] { XCTAssertFalse(Echo.matches(user, said), user) }
        for user in ["what about the sun", "tides stop", "how high are the tides", "why twice a day", "stop that is enough thank you"] { XCTAssertFalse(Echo.matches(user, tides), user) }
        XCTAssertFalse(Echo.matches("stop", "Press the stop button."))
        XCTAssertFalse(Echo.matches("", said))
        XCTAssertFalse(Echo.matches("hello", ""))
        XCTAssertEqual(Echo.removed(from: "the result is stop that", said), "stop that")
        XCTAssertEqual(Echo.removed(from: "stop that the gravitational pull of the", tides), "stop that")
        XCTAssertEqual(Echo.removed(from: "what is the result of six times six", said), "what is the result of six times six")
        XCTAssertEqual(Echo.removed(from: "the moon", tides), "the moon")
        XCTAssertEqual(Echo.removed(from: "", tides), "")
    }

    func testHearsNothingWhileItTalksOnlyWhenItMust() {
        let deaf = DeafWhileTalking(), speaker = SilentSpeaker(echoAfter: nil)
        speaker.start()
        speaker.play([Float](repeating: 0.5, count: speakerRate / 2))
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(deaf.pass([0.5], speaker), [0.5])
        XCTAssertTrue(deaf.start())
        XCTAssertFalse(deaf.start())
        XCTAssertEqual(deaf.pass([0.5], speaker), [0])
        // An echo in it keeps it on. Three seconds without one are headphones.
        let second = { (x: Float) in [Float](repeating: x, count: micRate) }
        for _ in 0..<3 { _ = deaf.pass(second(0.2), speaker) }
        XCTAssertTrue(deaf.isOn)
        for _ in 0..<3 { _ = deaf.pass(second(0.01), speaker) }
        XCTAssertFalse(deaf.isOn)
        XCTAssertEqual(deaf.pass([0.5], speaker), [0.5])
        XCTAssertTrue(deaf.start())
        speaker.flush()
        Thread.sleep(forTimeInterval: 1.1)
        XCTAssertEqual(deaf.pass([0.5], speaker), [0.5])
    }

    func testSkipMarkIsNeverSpoken() {
        var a = SkipMark()
        XCTAssertEqual(["[", "sk", "ip]", " ok"].map { a.add($0) }, ["", "", "", ""])
        XCTAssertTrue(a.skipped)
        var b = SkipMark()
        XCTAssertEqual(["Su", "re"].map { b.add($0) }, ["Su", "re"])
        var broken = SkipMark()
        XCTAssertEqual(["open", "_app", "{app:x}"].map { broken.add($0) }, ["", "", ""])
        XCTAssertTrue(broken.brokenCall)
        XCTAssertEqual(broken.call?.arguments["app"] as? String, "x")
        for (text, name, values) in [("call:open_app{app:<|\"|>Google Chrome<|\"|>}", "open_app", ["Google Chrome"]),
                                     ("open_app(app=\"Mail\")", "open_app", ["Mail"]),
                                     ("press_buttons{names:[\"5\",\"Multiply\", \"5\"]}", "press_buttons", ["5", "Multiply", "5"])] {
            var m = SkipMark()
            text.forEach { XCTAssertEqual(m.add(String($0)), "") }
            XCTAssertEqual(m.call?.name, name)
            XCTAssertEqual(m.call?.arguments["names"] as? [String] ?? [m.call?.arguments["app"] as? String ?? ""], values)
        }
        for text in ["open_app{", "open_app{}", "press_buttons{names:[\"5\",\"Mul"] {
            var m = SkipMark()
            _ = m.add(text)
            XCTAssertTrue(m.brokenCall)
            XCTAssertNil(m.call, text)
        }
        var c = SkipMark()
        XCTAssertEqual(c.add("[s") + c.add("o] yes"), "[so] yes")
    }

    /// Needs Ollama: BLOOD_VOICE_MODEL=gemma4:e4b-mlx swift test --filter testModelKnowsWhatIsMeant
    /// Models are never perfect here, so this allows one mistake in ten of each kind, and prints them all.
    func testModelKnowsWhatIsMeant() async throws {
        guard let model = ProcessInfo.processInfo.environment["BLOOD_VOICE_MODEL"] else { throw XCTSkip("no model given") }
        var steps: [String] = []
        func ask(_ text: String, after earlier: String?) async throws -> (meant: Bool, pressed: [String]) {
            let control = PracticeControl(), chat = Chat(model: model, mode: .local)
            for line in [earlier, text].compactMap({ $0 }).dropLast() {
                _ = try await chat.reply(to: line, say: { _ in }, act: { runTool($0, $1, said: $2, control: PracticeControl()) })
            }
            steps = []
            let meant = try await chat.reply(to: withoutFiller(text), say: { steps.append($0) }, act: {
                steps.append("<\($0) \($1 ?? "") for: \($2)>")
                return runTool($0, $1, said: $2, control: control)
            })
            return (meant, control.pressed)
        }
        let forIt: [(String?, String)] = [
            (nil, "what is the capital of france"), (nil, "um how do i like bake a loaf of bread"),
            (nil, "why does the moon always show the same side"), (nil, "can you open up the calculator"),
            (nil, "what time zone is denver in"), (nil, "tell me a joke"), (nil, "so like how many ounces are in a pound"),
            (nil, "who wrote moby dick no wait who wrote dracula"), (nil, "is it safe to eat raw cookie dough"),
            (nil, "i need a word that means very tired"), (nil, "blood drive are you there"), (nil, "remind me what a mortgage is"),
            ("name three planets", "and three more"), ("how far is the moon", "what about the sun"),
            ("what is the capital of peru", "say that again"), ("explain how tides work", "make it shorter"),
            ("tell me about rome", "yes please go on"), ("how do i boil an egg", "how long"),
            (nil, "whats eighteen percent of sixty"), (nil, "good morning"),
            // The next ones were added after the instructions were final.
            (nil, "whats a good gift for a ten year old"), (nil, "who was the first person in space"), (nil, "translate good night into spanish"),
            ("who wrote hamlet", "when did he die"), (nil, "um what does like osmosis mean"), (nil, "im bored give me something to do"),
            (nil, "who is taylor swift"), (nil, "what does the name kevin mean"), (nil, "how do i ask my boss for a raise"),
            (nil, "can you help me write a birthday message for my mom"), (nil, "open the calculator please"),
        ]
        let forOthers: [(String?, String)] = [
            (nil, "hey honey can you grab the kids from school at three"), (nil, "yeah mom i will call you back after dinner"),
            (nil, "no bob i sent you the invoice on tuesday"), (nil, "and now back to our studio for the weather tonight"),
            (nil, "sit rex sit good boy"), (nil, "hi yes i would like to order a large pizza for delivery"),
            (nil, "sarah did you feed the dog this morning"), (nil, "okay everyone lets start the meeting jim you go first"),
            (nil, "dont forget to like and subscribe to the channel"), (nil, "hang on a second im on a call"),
            (nil, "love you too bye"), (nil, "he shoots he scores what a goal in the final minute"),
            ("how far is the moon", "dad dinner is almost ready come downstairs"), ("name three planets", "yeah i am just talking to my computer babe"),
            ("explain how tides work", "tom can you close the door please"), (nil, "thank you for calling your call is important to us please hold"),
            // The next ones were added after the instructions were final.
            (nil, "alex your laundry is done"), (nil, "yes this is he who is calling"), (nil, "bella drop it drop the shoe"),
            (nil, "and that concludes tonights broadcast thank you for watching"), (nil, "could you hold the door for me"),
            ("who wrote hamlet", "no mom im not busy whats up"),
            (nil, "sweetie put your shoes on we are late"), (nil, "can you pass me the salt"),
            (nil, "kevin what time is your flight tomorrow"), (nil, "excuse me do you have this in a medium"),
            (nil, "grandma its me can you hear me"), (nil, "stay tuned after the break we have a special guest"),
            (nil, "jen open the window its hot in here"), (nil, "yeah just press the button on the coffee machine"),
            (nil, "mike turn off the calculator and do it in your head"), (nil, "previously on the show she said she would never come back"),
        ]
        let presses: [(String, [String])] = [
            ("press five times six no wait five times seven equals in the calculator", ["5", "Multiply", "7", "Equals"]),
            ("in the calculator um press like five times uh seven equals", ["5", "Multiply", "7", "Equals"]),
            ("on the calculator press eight plus i mean eight minus three equals", ["8", "Subtract", "3", "Equals"]),
            ("press nine divided by two sorry by three equals on the calculator", ["9", "Divide", "3", "Equals"]),
            ("in the calculator press six minus one no six minus two equals", ["6", "Subtract", "2", "Equals"]),
            ("press three times nine equals in the calculator", ["3", "Multiply", "9", "Equals"]),
            ("press seven plus two actually seven plus five equals in the calculator", ["7", "Add", "5", "Equals"]),
            // The next ones were added after the correction step was final.
            ("in the calculator press five plus one uh no five times one equals", ["5", "Multiply", "1", "Equals"]),
            ("press clear and then two times two sorry two times four equals on the calculator", ["Clear", "2", "Multiply", "4", "Equals"]),
            ("on the calculator press seven divided by one wait minus one equals", ["7", "Subtract", "1", "Equals"]),
            ("press four plus four equals in the calculator no never mind", []),
        ]
        var ignored: [String] = [], answered: [String] = [], wrong: [String] = []
        for (earlier, text) in forIt where try await !ask(text, after: earlier).meant { ignored.append(text) }
        for (earlier, text) in forOthers {
            let result = try await ask(text, after: earlier)
            if result.meant { answered.append(text) }
            XCTAssertEqual(result.pressed, [], "pressed for somebody else: " + text)
        }
        for (text, right) in presses {
            let pressed = try await ask(text, after: nil).pressed
            if pressed != right { wrong.append("\(pressed): \(text) => \(steps.joined())") }
        }
        print("RESULT \(model): ignored \(ignored.count)/\(forIt.count) \(ignored); answered \(answered.count)/\(forOthers.count) \(answered); wrong presses \(wrong.count)/\(presses.count) \(wrong)")
        XCTAssertLessThanOrEqual(ignored.count, forIt.count / 10)
        XCTAssertLessThanOrEqual(answered.count, forOthers.count / 10)
        // Pressing nothing is safe, so one of those is allowed. A wrong press is not.
        XCTAssertEqual(wrong.filter { !$0.hasPrefix("[]") }, [])
        XCTAssertLessThanOrEqual(wrong.count, 1)
    }

    /// Presses real buttons: BLOOD_VOICE_REAL=1 swift test --filter testRealCalculator, with Blood Drive running.
    func testRealCalculator() throws {
        guard ProcessInfo.processInfo.environment["BLOOD_VOICE_REAL"] != nil else { throw XCTSkip("not asked for") }
        let control = try SocketControl(path: Settings.socket)
        XCTAssertEqual(control.open("Calculator"), "Calculator is open and in front")
        XCTAssertEqual(control.press(["Clear", "5", "Multiply", "7", "Equals"]), "pressed 5 buttons. Calculator now shows 35")
        XCTAssertEqual(control.press(["Clear"] + buttonNames(["names": ["12.5", "+", "3", "="]])), "pressed 8 buttons. Calculator now shows 15.5")
        var stopSent = 0.0
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { stopSent = now(); control.stop() }
        let result = control.press(Array(repeating: "1", count: 200))
        print("RESULT stop: \(result), \(Int((now() - stopSent) * 1000)) ms after stop was sent")
        XCTAssertTrue(result.contains("of 200 buttons were pressed"), result)
        XCTAssertEqual(control.press(["Clear"]), "pressed 1 buttons. Calculator now shows 0")
    }

    func testStopEndsPracticePresses() {
        let control = PracticeControl()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { control.stop() }
        let result = control.press(Array(repeating: "1", count: 100))
        XCTAssertTrue(result.hasPrefix("stopped"), result)
        XCTAssertLessThan(control.pressed.count, 20)
    }

    /// A stand-in for the background app: a press waits until stop arrives on the other connection.
    func testSocketStopDoesNotWaitForAPress() throws {
        let stopped = DispatchSemaphore(value: 0)
        let path = try standIn(connections: 2) { request in
            if request.contains("\"stop\"") { stopped.signal(); return #"{"id":2,"ok":true}"# }
            stopped.wait()
            return #"{"id":1,"ok":false,"pressed":0,"error":{"code":"stopped","message":"Stopped."}}"#
        }
        let control = try SocketControl(path: path, target: { 1 })
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { control.stop() }
        XCTAssertEqual(control.press(["5"]), "error: Stopped. 0 of 1 buttons were pressed")
    }

    func testUpdatesAreFoundAndABadAnswerIsNot() async throws {
        let name = "blood-voice-test-\(UUID())", real = Updates.store
        Updates.store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { Updates.store.removePersistentDomain(forName: name); Updates.store = real }
        let mine = try XCTUnwrap(Updates.Version("0.1")), ok = "200 OK"
        for (status, body, answered, newer) in [
            (ok, #"{"tag_name":"v0.2.0","html_url":"https://example.com/bad"}"#, true, "0.2.0"),
            (ok, #"{"tag_name":"0.1.10"}"#, true, "0.1.10"),
            (ok, #"{"tag_name":"v0.1.0"}"#, true, nil),
            (ok, #"{"tag_name":"v0.0.9"}"#, true, nil),
            (ok, #"{"tag_name":"v0.2.0-beta"}"#, false, nil),
            (ok, #"{"tag_name":"9 <b>click</b>"}"#, false, nil),
            (ok, #"{"tag_name":7}"#, false, nil),
            (ok, "not json", false, nil),
            ("404 Not Found", #"{"message":"Not Found"}"#, false, nil),
            ("500 Error", #"{"tag_name":"v9.0.0"}"#, false, nil),
        ] as [(String, String, Bool, String?)] {
            Updates.store.removePersistentDomain(forName: name)
            XCTAssertTrue(Updates.isDue())
            let server = try StandInSite(status, body)
            let got = await Updates.check(mine, at: server.address)
            XCTAssertEqual(got, answered, body)
            XCTAssertEqual(Updates.available(mine)?.description, newer, body)
            // Any answer counts for the day.
            XCTAssertFalse(Updates.isDue(), body)
            XCTAssertTrue(Updates.isDue(Date().addingTimeInterval(86401)), body)
            let asked = server.asked.lowercased()
            XCTAssertTrue(asked.contains("user-agent: blood-drive\r\n"), asked)
            XCTAssertTrue(asked.contains("accept-language: en\r\n"), asked)
            XCTAssertFalse(asked.contains("cookie") || asked.contains("darwin") || asked.replacingOccurrences(of: "127.0.0.1", with: "").contains("0.1"), asked)
        }
        // Offline: nobody was asked, and what is known stays.
        Updates.store.removePersistentDomain(forName: name)
        var settings = Settings()
        XCTAssertTrue(VoiceApp.mayCheck(.off, settings))
        XCTAssertFalse(VoiceApp.mayCheck(.starting, settings) || VoiceApp.mayCheck(.on, settings))
        settings.checkUpdates = false
        XCTAssertFalse(VoiceApp.mayCheck(.off, settings))
        Updates.store.set("0.3.0", forKey: "newestVersion")
        let offline = await Updates.check(mine, at: URL(string: "http://127.0.0.1:9")!)
        XCTAssertFalse(offline)
        XCTAssertTrue(Updates.isDue())
        XCTAssertEqual(Updates.available(mine)?.description, "0.3.0")
        XCTAssertNil(Updates.available(nil))
        XCTAssertEqual(Updates.page.absoluteString, "https://github.com/Mariano215/blood-drive/releases/latest")
    }

    func testTheUpdateSwitchIsSaved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/settings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertTrue(Settings.load(from: file).checkUpdates)
        try Settings.save("check-updates", "off", to: file)
        XCTAssertEqual(Settings.all(in: file)?["check_updates"] as? Bool, false)
        XCTAssertFalse(Settings.load(from: file).checkUpdates)
    }

    func testASumIsNotAnsweredWithoutAPress() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        let press = #"{"message":{"content":"","tool_calls":[{"function":{"name":"press_buttons","arguments":{"names":["5","Multiply","8","Equals"]}}}]}}"#
        let forty = #"{"message":{"content":"The result is forty."}}"#
        let which = #"{"message":{"content":"Five times what?"}}"#
        for (words, script, spoken, presses) in [
            ("press five times eight", [press, forty], "The result is forty.", 1),
            ("press five times eight", [forty, press, forty], "The result is forty.", 1),
            ("press five times eight", [forty, forty], Chat.noPress, 0),
            ("press five times eight", [forty, which], "Five times what?", 0),
            ("what is five times eight", [forty], "The result is forty.", 0),
        ] {
            ScriptedModel.replies = script
            var heard = "", count = 0
            let meant = try await Chat(model: "scripted", mode: .text).reply(to: words, say: { heard += $0 }, act: { _, _, _ in
                count += 1
                return "pressed 4 buttons. Calculator now shows 40"
            })
            XCTAssertTrue(meant)
            XCTAssertEqual(heard, spoken, "\(script)")
            XCTAssertEqual(count, presses, "\(script)")
            XCTAssertEqual(ScriptedModel.replies, [], "\(script)")
        }
        XCTAssertTrue(asksForSum("open the calculator and press 12 + 30"))
        XCTAssertFalse(asksForSum("press the five button"))
        XCTAssertFalse(asksForSum("open calculator"))
    }

    func testNoSecondTryWhenOnlyTheUserCanHelp() throws {
        for (code, final) in [("declined", true), ("blocked_app", true), ("bad_settings", true), ("not_found", false), ("timeout", false)] {
            let path = try standIn(connections: 2, forever: true) { _ in #"{"id":1,"ok":false,"pressed":0,"error":{"code":"\#(code)","message":"No."}}"# }
            let control = try SocketControl(path: path, target: { 1 })
            XCTAssertEqual(control.open("Notes"), final ? "error: No. Do not try again." : "error: No.", code)
            XCTAssertEqual(control.press(["5"]).contains("Do not try again."), final, code)
        }
    }

    private func mac(_ major: Int, _ minor: Int) -> OperatingSystemVersion { OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0) }

    func testARefusalByMacOSSaysWhatIsMissing() throws {
        let path = try standIn(connections: 2, forever: true) { _ in #"{"id":1,"ok":false,"pressed":0,"error":{"code":"not_trusted","message":"No."}}"# }
        let control = try SocketControl(path: path, target: { 1 })
        // Without the window, as in a source build.
        let alone = try XCTUnwrap(Permission.sentence(in: control.open("Notes")))
        XCTAssertTrue(alone.hasPrefix("macOS doesn't let me use Notes yet. Allow Blood Drive in System Settings") && alone.hasSuffix("open it again."), alone)
        var apps: [String] = []
        control.refused = { apps.append($0) }
        XCTAssertEqual(Permission.sentence(in: control.open("Notes")), "macOS doesn't let me use Notes yet. The window on your screen shows what to allow.")
        XCTAssertEqual(Permission.sentence(in: control.press(["5"])), "macOS doesn't let me use Calculator yet. The window on your screen shows what to allow.")
        XCTAssertEqual(apps, ["Notes", "Calculator"])
        XCTAssertTrue(control.open("Notes").hasPrefix("error") && control.open("Notes").contains("Do not try again."))
        XCTAssertNil(Permission.sentence(in: "error: No. Do not try again."))
        for (version, page) in [((15, 7), "Accessibility"), ((26, 0), "Accessibility"), ((27, 0), "Device Control and Data Access"), ((27, 2), "Device Control and Data Access"), ((27, 3), "Protection Override"), ((28, 0), "Protection Override")] {
            XCTAssertTrue(Permission.result("Notes", shows: false, mac: mac(version.0, version.1)).contains(page), page)
        }
    }

    func testTheRefusalIsSaidAsItIs() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        let vague = #"{"message":{"content":"I can't control that app right now."}}"#
        for (words, call) in [("open notes", #"{"name":"open_app","arguments":{"app":"Notes"}}"#),
                              ("press five times eight", #"{"name":"press_buttons","arguments":{"names":["5","Multiply","8","Equals"]}}"#)] {
            ScriptedModel.replies = [#"{"message":{"content":"","tool_calls":[{"function":\#(call)}]}}"#, vague]
            var heard = ""
            let result = Permission.result("Notes", shows: true)
            let meant = try await Chat(model: "scripted", mode: .text).reply(to: words, say: { heard += $0 }, act: { _, _, _ in result })
            XCTAssertTrue(meant)
            XCTAssertEqual(heard, Permission.sentence(in: result))
            XCTAssertEqual(ScriptedModel.replies, [vague], "the model is not asked for its own words")
        }
    }

    func testTheStepsOfThePermission() {
        // Before macOS 27.3 the answer is about every app.
        var p = Permission(mac: mac(27, 2))
        p.heard(allowed: true)
        XCTAssertEqual(p.step, .hidden, "with the permission there is no window")
        p.heard(allowed: false)
        XCTAssertEqual(p.step, .missing)
        p.close()
        p.heard(allowed: false)
        XCTAssertEqual(p.step, .hidden, "the person closed it")
        p.refused("Notes")
        XCTAssertEqual(p.step, .refused("Notes"))
        p.heard(allowed: false)
        XCTAssertEqual(p.step, .refused("Notes"))
        p.heard(allowed: true)
        XCTAssertEqual(p.step, .there)
        p.heard(allowed: false)
        XCTAssertEqual(p.step, .missing, "it was taken back")
        // From 27.3 on, "yes" is only about some app.
        p = Permission(mac: mac(27, 3))
        p.refused("Notes")
        p.heard(allowed: true)
        XCTAssertEqual(p.step, .refused("Notes"))
        p.worked()
        XCTAssertEqual(p.step, .hidden)
        p.refused("Notes")
        p.heard(allowed: false)
        p.heard(allowed: true)
        XCTAssertEqual(p.step, .there)
        XCTAssertTrue(p.words.text.contains("at least one app"))
        XCTAssertFalse(p.words.title.contains("its permission"))
        p.worked()
        p.close()
        p.reopen()
        p.heard(allowed: false)
        XCTAssertEqual(p.step, .missing)
    }

    /// The window is made, but never shown.
    @MainActor func testThePermissionWindow() throws {
        _ = NSApplication.shared
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        for version in [mac(26, 0), mac(27, 2), mac(27, 3)] {
            var got: [String] = [], fronts = 0
            let app = URL(fileURLWithPath: "/Applications/Blood Drive.app")
            let w = PermissionWindow(app, Permission(mac: version), stays: 0.1, open: { got.append($0.absoluteString) }, show: { got.append($0.path) }, restart: { got.append("restart") })
            func change(_ c: (inout Permission) -> Void) { w.change(front: { _ in fronts += 1 }, c) }
            let all = views(try XCTUnwrap(w.window.contentView))
            func shown() -> String { all.filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " ") }
            for (name, step) in [("missing", { $0.heard(allowed: false) }), ("refused", { $0.refused("Notes") })] as [(String, (inout Permission) -> Void)] {
                change(step)
                XCTAssertTrue(shown().contains(Permission.page(version)) && shown().contains("older Blood Drive"), shown())
                w.window.layoutIfNeeded()
                for label in all.compactMap({ $0 as? NSTextField }) where !label.isHidden {
                    XCTAssertLessThanOrEqual(label.frame.maxX, w.window.frame.width, label.stringValue)
                    XCTAssertGreaterThanOrEqual(label.frame.height + 1, label.sizeThatFits(NSSize(width: label.frame.width, height: 10000)).height, label.stringValue)
                }
                // Somebody clicked Restart in place of the other one.
                func place(_ title: String) throws -> NSRect { let b = try XCTUnwrap(all.first { ($0 as? NSButton)?.title == title }); return b.convert(b.bounds, to: nil) }
                XCTAssertGreaterThan(try place("Open System Settings").minY - place("Restart Blood Drive").maxY, 60)
                if let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"], let view = w.window.contentView?.superview {
                    let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: picture)
                    try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/permission-\(name)-\(version.majorVersion).\(version.minorVersion).png"))
                }
            }
            all.compactMap { $0 as? NSButton }.forEach { $0.performClick(nil) }
            XCTAssertEqual(got.sorted(), ["/Applications/Blood Drive.app", "restart", Permission.settings.absoluteString].sorted())
            change { $0.heard(allowed: false); $0.heard(allowed: true) }
            XCTAssertEqual(w.permission.step, .there)
            XCTAssertTrue(all.compactMap { $0 as? NSButton }.allSatisfy(\.isHiddenOrHasHiddenAncestor))
            XCTAssertEqual(fronts, 3)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            XCTAssertEqual(w.permission.step, .hidden, "it goes away by itself")
            XCTAssertFalse(w.window.isVisible)
        }
    }

    func testAConnectionFollowsARestart() throws {
        let path = NSTemporaryDirectory() + "bd-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(path) }
        /// Serves one connection for one request, and then ends.
        func serve(_ name: String) {
            unlink(path)
            let server = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
            _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            listen(server, 4)
            DispatchQueue.global().async {
                let fd = accept(server, nil, nil)
                var bytes = [UInt8](repeating: 0, count: 4096)
                let n = read(fd, &bytes, bytes.count)
                if n > 0 { _ = "{\"ok\":true,\"from\":\"\(name)\"}\n".withCString { write(fd, $0, strlen($0)) } }
                close(server)
                close(fd)
            }
        }
        serve("old")
        let line = try LineSocket(path: path)
        XCTAssertEqual(try line.ask(["id": 1])["from"] as? String, "old")
        usleep(100_000)
        // The new one needs a moment to start.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { serve("new") }
        XCTAssertEqual(try line.ask(["id": 2])["from"] as? String, "new")
        usleep(100_000)
        unlink(path)
        XCTAssertThrowsError(try line.ask(["id": 3]))
    }

    func testMeterAllowsRefusesAndMayBeMissing() throws {
        let ok = try standIn(connections: 1) { _ in #"{"id":1,"ok":true,"meter":{"limit":"ok"}}"# }
        XCTAssertNoThrow(try XCTUnwrap(Meter(path: ok)).allow(model: "m"))
        let full = try standIn(connections: 1) { _ in #"{"id":1,"ok":false,"error":{"code":"over_limit","message":"Limit."}}"# }
        XCTAssertThrowsError(try XCTUnwrap(Meter(path: full)).allow(model: "m"))
        let old = try standIn(connections: 1) { _ in #"{"id":1,"ok":false,"error":{"code":"bad_request","message":"?"}}"# }
        XCTAssertThrowsError(try XCTUnwrap(Meter(path: old)).allow(model: "m"))
        XCTAssertNil(Meter(path: "/nowhere"))
    }

    func testMeterReportsTheLimitAndSendsTotals() throws {
        var seen = ""
        let path = try standIn(connections: 1) { seen = $0; return #"{"id":1,"ok":true,"meter":{"limit":"reached"}}"# }
        let done = expectation(description: "reply")
        let meter = try XCTUnwrap(Meter(path: path))
        meter.record(model: "m", session: "s", counting: "total", units: ["audio_seconds": 42]) { XCTAssertEqual($0, "the spending limit is reached"); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertTrue(seen.contains(#""counting":"total""#) && seen.contains("42"), seen)
    }

    /// Answers one request on each connection, or all of them if `forever`.
    private func standIn(connections: Int, forever: Bool = false, _ answer: @escaping (String) -> String) throws -> String {
        let path = NSTemporaryDirectory() + "bd-\(UUID().uuidString.prefix(8)).sock"
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        addTeardownBlock { close(server); unlink(path) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(bound, 0)
        listen(server, 4)
        for _ in 0..<connections {
            DispatchQueue.global().async {
                let fd = accept(server, nil, nil)
                var bytes = [UInt8](repeating: 0, count: 4096)
                repeat {
                    let n = read(fd, &bytes, bytes.count)
                    guard n > 0 else { return }
                    let reply = answer(String(decoding: bytes[0..<n], as: UTF8.self)) + "\n"
                    _ = reply.withCString { write(fd, $0, strlen($0)) }
                } while forever
            }
        }
        return path
    }

    func testTalkingFollowsTheSound() {
        var heard: [Bool] = []
        let t = Talking { heard.append($0) }
        t.queued(loud: false)()
        XCTAssertEqual(heard, [])
        let a = t.queued(loud: true), b = t.queued(loud: true)
        a()
        XCTAssertEqual(heard, [true])
        XCTAssertTrue(t.playing(within: 0))
        t.hold(true)
        t.hold(false)
        XCTAssertEqual(heard, [true, false, true])
        t.flushed()
        XCTAssertEqual(heard, [true, false, true, false])
        XCTAssertFalse(t.playing(within: 0))
        XCTAssertTrue(t.playing(within: 5))
        // A late report from before the flush does not count against the next sound.
        let c = t.queued(loud: true)
        b()
        XCTAssertEqual(heard.last, true)
        c()
        XCTAssertEqual(heard, [true, false, true, false, true, false])
    }

    func testTheVoiceGoesOnWhenFangIsGone() throws {
        let fang = try XCTUnwrap(FangHelper(program: URL(fileURLWithPath: "/usr/bin/true")))
        Thread.sleep(forTimeInterval: 0.3)
        for _ in 0..<5 { fang.talk(true) }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNil(FangHelper(program: URL(fileURLWithPath: "/nowhere/Fang")))
    }

    func testFangHearsHisOrdersAndEndsWithTheTalk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("Fang")
        try Data("#!/bin/sh\ncat > '\(folder.path)/heard'\necho end >> '\(folder.path)/heard'\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let fang = try XCTUnwrap(FangHelper(program: program))
        fang.tell("home 1.0 2.0 3.0 4.0")
        fang.talk(true)
        fang.end()
        fang.talk(false)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("heard"), encoding: .utf8), "home 1.0 2.0 3.0 4.0\ntalking\nend\n")
    }

    /// Plays a very quiet tone, so it only runs with BLOOD_SOUND=1.
    func testTalkingFollowsTheRealSpeaker() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_SOUND"] == "1", "Needs BLOOD_SOUND=1")
        let tone = (0..<speakerRate).map { 0.012 * sin(Float($0) * 0.06) }
        for speed in [1, 1.3] {
            let lock = NSLock()
            var heard: [(Bool, Double)] = []
            let audio = LiveAudio(speed: speed) { on in lock.withLock { heard.append((on, now())) } }
            try audio.startSpeaker()
            audio.play(tone)
            try await Task.sleep(for: .seconds(2))
            XCTAssertEqual(lock.withLock { heard.map(\.0) }, [true, false])
            XCTAssertEqual(heard[1].1 - heard[0].1, 1 / speed, accuracy: 0.35)
            audio.play(tone)
            try await Task.sleep(for: .milliseconds(200))
            audio.hold()
            audio.flush()
            audio.release()
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(lock.withLock { heard.map(\.0) }, [true, false, true, false])
            audio.stop()
        }
    }
}

/// Answers in place of Ollama, one line for each question.
private final class ScriptedModel: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 11434 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let line = Self.replies.isEmpty ? #"{"error":"no reply left"}"# : Self.replies.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((line + "\n").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A web site that gives one answer, in place of GitHub.
private final class StandInSite: @unchecked Sendable {
    let address: URL
    private let done = DispatchSemaphore(value: 0)
    private var request = ""
    var asked: String { done.wait(); done.signal(); return request }

    init(_ status: String, _ body: String) throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        var place = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        place.sin_family = sa_family_t(AF_INET)
        place.sin_addr.s_addr = inet_addr("127.0.0.1")
        withUnsafeMutablePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = Darwin.bind(server, $0, size)
            getsockname(server, $0, &size)
        } }
        listen(server, 1)
        address = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: place.sin_port))/latest")!
        DispatchQueue.global().async { [self] in
            let fd = accept(server, nil, nil)
            var bytes = [UInt8](repeating: 0, count: 8192)
            let n = read(fd, &bytes, bytes.count)
            request = String(decoding: bytes[0..<max(n, 0)], as: UTF8.self)
            let reply = "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            _ = reply.withCString { write(fd, $0, strlen($0)) }
            close(fd)
            close(server)
            done.signal()
        }
    }
}
