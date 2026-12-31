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
                // The window reads the real lists when it opens, and would replace these.
                try await Task.sleep(for: .milliseconds(400))
                if mode == .text { // The other page looks the same in each mode.
                    model.blocked = ["com.apple.Notes", "/opt/tool"]
                    model.allowed = ["com.apple.calculator"]
                    model.builtIn = [.init(id: "com.apple.Terminal", name: "Terminal"), .init(id: "com.apple.shortcuts", name: "Shortcuts")]
                    model.unblocked = ["com.apple.shortcuts"]
                    model.added = [.init(path: "/Applications/Comfy Desktop.app", bundleID: "com.example.comfy", names: ["comfy", "my pictures"])]
                    model.addNote = "“Notes” is the name of another app, Notes."
                }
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
        // The lists of this page can be long, and the smallest MacBook screens show less than 800 points.
        let model = SettingsModel()
        model.builtIn = (0..<40).map { .init(id: "com.example.\($0)", name: "App \($0)") }
        XCTAssertLessThan(SettingsWindow.make(model, page: .safety).frame.height, 750)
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
                return request.contains("ping") ? (new ? #"{"ok":true,"features":["session","everyday"]}"# : #"{"ok":true}"#) : #"{"ok":true}"#
            }
            let control = try SocketControl(path: path)
            control.session = "abc"
            _ = control.open("Notes")
            _ = control.open("Notes")
            let opens = lock.withLock { seen.filter { $0.contains("open") } }
            XCTAssertEqual(opens.map { $0.contains("abc") }, [new, new])
            XCTAssertEqual(opens.map { $0.contains("meant") }, [new, new], "an app that the user named needs no question")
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
        XCTAssertEqual(buttonNames(["names": [5, "negate"]]), ["5", "Change Sign"])
        // As a person on a MacBook asked for it.
        let sum = ["5", "4", "0", "0", "Multiply", "2", "0", "Percent"]
        for names in [["5400", "x", "20", "%"], ["5,400", "Multiply", "20%"], ["5400", "times", "20", "percent"], ["5400 x 20%"], ["5400", "Multiply", "20", "Percent"]] {
            XCTAssertEqual(buttonNames(["names": names]), sum, "\(names)")
        }
        XCTAssertEqual(buttonNames(["names": ["1,5", "Square root", "", "+"]]), ["1,5", "Square root", "", "Add"])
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
        XCTAssertEqual(Settings().actions, .apps)
        XCTAssertTrue(PracticeControl().close("Mail").hasPrefix(PracticeControl.mark))
        // Versions up to 0.3 called it that.
        var old = Settings()
        XCTAssertNoThrow(try old.set("actions", "calculator"))
        XCTAssertEqual(old.actions, .apps)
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

    func testASignAloneIsNotFiller() {
        XCTAssertEqual(withoutFiller("um use the calculator to enter 5400 x 20 %"), "use the calculator to enter 5400 x 20 %")
        XCTAssertEqual(withoutFiller("press 12 + 30 uh"), "press 12 + 30")
        XCTAssertEqual(withoutFiller("um ..."), "")
    }

    func testEveryNumberOfASumIsPressed() {
        func press(_ names: [Any], _ said: String) -> [String] {
            let control = PracticeControl()
            _ = runTool("press_buttons", ["names": names], said: said, control: control)
            return control.pressed
        }
        let said = "what is 20 percent of 5,400 in the calculator"
        XCTAssertEqual(press([5400, "Multiply", 20, "Percent"], said).count, 10, "with Clear and Equals")
        XCTAssertEqual(press([5, 4, 0, "Percent", "Multiply", 2, 0, "Percent"], said), [], "5400 is missing")
        XCTAssertEqual(press(["12.5", "Add", 3], "calculate 12.5 plus 3").count, 8)
        // Numbers in words are left to the model, and so is a sentence with a correction.
        XCTAssertEqual(press([5, "Multiply", 8], "press five times eight").count, 5)
        XCTAssertEqual(press([5, "Multiply", 8], "press 5 times 7 no wait 8").count, 5)
    }

    func testANumberIsNeverPressedWithOtherDigits() {
        for said in ["5400", "5,400", "5 400", "54 hundred", "fifty four hundred", "fifty-four hundred", "five thousand four hundred", "5 thousand 400", "five four zero zero"] {
            let sum = "calculate \(said) x 20 %"
            for (number, right) in [(5400, true), (5040, false), (540, false), (54, false), (4500, false)] {
                let control = PracticeControl()
                let result = runTool("press_buttons", ["names": [number, "Multiply", 20, "Percent", "Equals"]], said: sum, control: control)
                XCTAssertEqual(control.pressed.joined(separator: " "), right ? "Clear 5 4 0 0 Multiply 2 0 Percent Equals" : "", "\(said) as \(number): \(result)")
            }
        }
        XCTAssertEqual(buttonNames(["names": ["5,400"]]), ["5", "4", "0", "0"])
        XCTAssertEqual(buttonNames(["names": ["5 400"]]), ["5", "4", "0", "0"])
        // What can be read in two ways, or not at all, stops nothing.
        for (said, names) in [("add two hundred and ten", [200, "Add", 10] as [Any]), ("add two hundred and ten to 5", [210, "Add", 5]), ("press five times eight and tell me which one", [5, "Multiply", 8]),
                              ("add five and ten", [5, "Add", 10]), ("press 500-400", [500, "Subtract", 400]), ("press one point five plus two", ["1.5", "Add", 2]), ("press nineteen eighty plus 5", [1980, "Add", 5])] {
            XCTAssertNil(missingNumber(buttonNames(["names": names]), said: said), said)
        }
        XCTAssertEqual(missingNumber(["5", "0"], said: "fifty, four hundred"), "400")
        XCTAssertEqual(saidNumbers("two million three hundred thousand and one hundred twenty one"), [[["2300121"], ["2300000", "121"]]])
    }

    func testASumIsSaidFromTheButtonsAndTheDisplay() {
        func said(_ names: [String], _ shows: String?) -> String? { sumSentence(in: withSumSaid("pressed \(names.count) buttons" + (shows.map { ". Calculator now shows \($0)" } ?? ""), names)) }
        let sum = buttonNames(["names": [5400, "x", 20, "%", "="]])
        XCTAssertEqual(said(sum, "1,080"), "5400 times 20 percent is 1080.")
        XCTAssertEqual(said(sum, "\u{200E}1080"), "5400 times 20 percent is 1080.")
        XCTAssertEqual(said(sum, nil), "I pressed 5400 times 20 percent in Calculator.")
        XCTAssertEqual(said(sum, "Not a number"), "I pressed 5400 times 20 percent in Calculator.")
        XCTAssertEqual(said(["9", "Clear", "5", "Subtract", "1", "Point", "5", "Equals"], "-3.5"), "5 minus 1.5 is minus 3.5.")
        XCTAssertEqual(said(["5", "Subtract", "8", "Equals"], "\u{2212}3"), "5 minus 8 is minus 3.")
        let en = Locale(identifier: "en_US"), de = Locale(identifier: "en_DE"), fr = Locale(identifier: "fr_FR")
        for (display, locale, number) in [("3.5", en, "3.5"), ("1,234.5", en, "1234.5"), ("3,5", de, "3.5"), ("1.234,5", de, "1234.5"), ("1\u{202F}234,5", fr, "1234.5"), ("0,25", de, "0.25"), ("1e+20", en, "1e+20")] {
            XCTAssertEqual(shownNumber(display, locale), number, display)
        }
        for (display, locale) in [("Not a number", en), ("", en), ("3.5", fr), ("3;5", en), ("\u{663}", en)] { XCTAssertNil(shownNumber(display, locale), display) }
        XCTAssertNil(said(["Clear"], "0"))
        XCTAssertNil(said(["5", "Equals"], "5"))
        XCTAssertNil(sumSentence(in: withSumSaid("stopped after 2 of 9 presses", sum)))
        XCTAssertNil(sumSentence(in: withSumSaid("error: it failed", sum)))
    }

    func testPercentGoesToTheNumberThatTheUserMeans() {
        XCTAssertEqual(percentNumbers("20 % of 5,400 and 12.5% and twenty five percent and ten percent"), ["20", "12.5", "25", "10"])
        XCTAssertEqual(percentNumbers("press one hundred percent"), ["100"])
        XCTAssertEqual(percentNumbers("what is a percent"), [])
        let right = ["5", "0", "Multiply", "2", "0", "Percent", "Equals"]
        for wrong in [["5", "0", "Percent", "Multiply", "2", "0", "Percent", "Equals"], ["5", "0", "Percent", "Multiply", "2", "0", "Equals"], ["5", "0", "Divide", "2", "0", "Percent", "Equals"], right] {
            XCTAssertEqual(withPercentInPlace(wrong, said: "what is twenty percent of fifty"), right)
        }
        XCTAssertEqual(withPercentInPlace(["8", "0", "Percent", "Add", "1", "0"], said: "add 10 % to 80"), ["8", "0", "Add", "1", "0", "Percent"])
        // As the model wrote it once.
        XCTAssertEqual(withPercentInPlace(buttonNames(["names": [7, 5, "Percent", "of", 8, "Percent", "Equals"]]), said: "what is 8 percent of 75"), ["7", "5", "Multiply", "8", "Percent", "Equals"])
        // Another way to the same result stays, and so does what the words don't settle.
        let tenth = ["5", "0", "Multiply", "0", "Point", "2", "Equals"]
        XCTAssertEqual(withPercentInPlace(tenth, said: "20 percent of 50"), tenth)
        XCTAssertEqual(withPercentInPlace(["2", "0", "Add", "2", "0", "Percent"], said: "add 20 percent to 20"), ["2", "0", "Add", "2", "0", "Percent"])
        XCTAssertNil(withPercentInPlace(["2", "0", "Percent", "Add", "2", "0", "Percent"], said: "add 20 percent to 20"))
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
            (nil, "make me laugh"), (nil, "pick a number between one and ten"), (nil, "write me a short poem about rain"),
            ("explain how tides work", "add a bit more detail"),
            (nil, "make up a name for my cat"), (nil, "give me a short answer is coffee bad for you"),
            // These after the rules for percent.
            (nil, "whats the difference between a crow and a raven"), (nil, "tell me something about the ocean"), (nil, "how many cups are in a gallon"),
            // And these for the last run.
            (nil, "whats another word for happy"), (nil, "tell me how a rainbow forms"),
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
            (nil, "put your phone away at the table"), (nil, "jake turn the music down please"),
            (nil, "okay class open your books to page ten"), (nil, "karen can you send me the file by friday thanks"),
            (nil, "lisa empty the dishwasher please"), (nil, "just print it and leave it on my desk mark"),
            (nil, "paul could you write that down for me"), (nil, "delete my number and never call again dave"), (nil, "mom can you find my blue shirt"),
            // These after the rules for percent.
            (nil, "tell your brother that dinner is ready"), (nil, "nina the delivery guy is at the door"), (nil, "text me when you land have a safe flight"),
            // And these for the last run.
            (nil, "ellen tell him i said hi"), (nil, "turn left at the next light"), (nil, "coach put me in the game"),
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
        // As a person asked for it. More than one way is right.
        let percent = ["5", "4", "0", "0", "Multiply", "2", "0", "Percent"]
        let percents: [(String, [[String]])] = [
            ("use the calculator to enter 5400 x 20 %", [percent, percent + ["Equals"]]),
            ("what is 20 percent of 5400 in the calculator", [percent, percent + ["Equals"], ["2", "0", "Percent", "Multiply", "5", "4", "0", "0", "Equals"]]),
            ("press ten percent of ninety on the calculator", [["9", "0", "Multiply", "1", "0", "Percent", "Equals"], ["1", "0", "Percent", "Multiply", "9", "0", "Equals"]]),
            // These after the rules for percent.
            ("on the calculator what is 45 % of 1200", [["1", "2", "0", "0", "Multiply", "4", "5", "Percent", "Equals"], ["4", "5", "Percent", "Multiply", "1", "2", "0", "0", "Equals"]]),
            ("calculate 80 plus fifteen percent", [["8", "0", "Add", "1", "5", "Percent", "Equals"]]),
            ("calculate 12.5 + 300", [["1", "2", "Point", "5", "Add", "3", "0", "0", "Equals"]]),
            // And these for the last run.
            ("what is 8 percent of 75 on the calculator", [["7", "5", "Multiply", "8", "Percent", "Equals"], ["8", "Percent", "Multiply", "7", "5", "Equals"]]),
            ("enter 940 divided by 4 in the calculator", [["9", "4", "0", "Divide", "4", "Equals"]]),
        ]
        // These two need no model, if the app is on this Mac.
        let direct = [("close xcode", "<close_app"), ("open comfy desktop", "<open_app")]
        let tasks = [
            "write a note in notes that says buy milk", "in textedit turn on wrap to page", "um can you like create a new folder in finder",
            "open mail and search for the invoice from bob", "write hello no wait write goodbye in textedit",
            "set a timer for ten minutes in the clock app", "delete the last note in notes", "add milk to my shopping list in reminders",
            // The next ones were added after the question that finds tasks was final.
            "close the safari window", "turn on dark mode", "find my tax file from last year", "reply to annas email and say yes",
            "move the screenshot to the trash", "play some jazz in music", "change the font to arial in textedit",
            "make a new event for friday at noon in calendar",
            // And these after its second change.
            "empty the trash", "minimize this window", "print the page in preview", "create a reminder to pay rent on the first",
            "put todays date at the top of my note", "forward the last email to my boss", "turn the volume down", "copy the first line and paste it at the end",
            // And these after its last change.
            "write an email to karen about the meeting", "select all the text and delete it", "find the photos from paris", "tell bob in messages that i am late",
            // And these after the rules for percent.
            "tell maria in messages that dinner is at seven", "archive the newest email", "rename this folder to taxes", "show my calendar for next week",
            // And these for the last run.
            "mute the sound", "mark this message as unread", "raise the brightness a little", "share this page with my sister",
        ]
        var ignored: [String] = [], answered: [String] = [], wrong: [String] = [], notStarted: [String] = [], startedWrongly: [String] = []
        let started = { (tool: String) in steps.contains { $0.hasPrefix(tool) } }
        for (earlier, text) in forIt {
            if try await !ask(text, after: earlier).meant { ignored.append(text) }
            if started("<do_task") { startedWrongly.append(text) }
        }
        for (earlier, text) in forOthers {
            let result = try await ask(text, after: earlier)
            if result.meant { answered.append(text) }
            if started("<do_task") { startedWrongly.append(text) }
            XCTAssertEqual(result.pressed, [], "pressed for somebody else: " + text)
        }
        for (text, right) in presses.map({ ($0.0, [$0.1]) }) + percents {
            let pressed = try await ask(text, after: nil).pressed
            if !right.contains(pressed) { wrong.append("\(pressed): \(text) => \(steps.joined())") }
        }
        for (text, tool) in tasks.map({ ($0, "<do_task") }) + direct {
            _ = try await ask(text, after: nil)
            if !started(tool) { notStarted.append("\(text) => \(steps.joined())") }
        }
        print("RESULT tasks: not started \(notStarted.count)/\(tasks.count + direct.count) \(notStarted); started wrongly \(startedWrongly.count) \(startedWrongly)")
        print("RESULT \(model): ignored \(ignored.count)/\(forIt.count) \(ignored); answered \(answered.count)/\(forOthers.count) \(answered); wrong presses \(wrong.count)/\(presses.count + percents.count) \(wrong)")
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

    func testTheSumIsSaidInPlaceOfTheModelsWords() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        // A second call of the model would fail, because it has no answer.
        ScriptedModel.replies = [#"{"message":{"content":"","tool_calls":[{"function":{"name":"press_buttons","arguments":{"names":["5","Multiply","8","Equals"]}}}]}}"#]
        var heard = ""
        _ = try await Chat(model: "scripted", mode: .local).reply(to: "press five times eight", say: { heard += $0 }, act: { _, _, _ in
            withSumSaid("pressed 4 buttons. Calculator now shows 40", ["5", "Multiply", "8", "Equals"])
        })
        XCTAssertEqual(heard, "5 times 8 is 40.")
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
        XCTAssertTrue(asksForSum("use the calculator to enter 5400 x 20 %"))
        XCTAssertTrue(asksForSum("use the calculator to enter 5400 at 20 percent"))
        XCTAssertFalse(asksForSum("press the five button"))
        XCTAssertFalse(asksForSum("open calculator"))
        // Only a sum for Calculator goes on without the question if it is a task.
        let apps = ["Calculator", "Notes", "TextEdit"]
        for yes in ["press five times eight", "use the calculator to enter 5400 x 20 %"] { XCTAssertTrue(isOnlySum(yes, installed: apps), yes) }
        for no in ["in notes type five plus six", "open notes and calculator and press five plus six", "press the five button"] { XCTAssertFalse(isOnlySum(no, installed: apps), no) }
        XCTAssertTrue(isOnlySum("in notes type five plus six", installed: ["Calculator"]), "only an installed app counts")
    }

    func testNoSecondTryWhenOnlyTheUserCanHelp() throws {
        for (code, final) in [("bad_settings", true), ("not_found", false)] {
            let path = try standIn(connections: 2, forever: true) { _ in #"{"id":1,"ok":false,"pressed":0,"error":{"code":"\#(code)","message":"No."}}"# }
            let control = try SocketControl(path: path, target: { 1 })
            XCTAssertEqual(control.open("Notes"), final ? "error: No. Do not try again." : "error: No.", code)
            XCTAssertEqual(control.press(["5"]).contains("Do not try again."), final, code)
        }
    }

    /// The user hears these as they are.
    func testAnAppThatIsBlockedOrStaysOpenIsSaidPlainly() throws {
        for (code, words) in [("declined", "didn't allow it"), ("blocked_app", "You can allow it in Settings"), ("still_open", "still open"), ("not_open", "is not open"), ("timeout", "is starting")] {
            let path = try standIn(connections: 2, forever: true) { _ in #"{"id":1,"ok":false,"error":{"code":"\#(code)","message":"No."}}"# }
            let control = try SocketControl(path: path, target: { 1 })
            for result in [control.open("Notes"), control.close("Notes")] {
                let said = try XCTUnwrap(Permission.sentence(in: result), code)
                XCTAssertTrue(said.contains("Notes") && said.contains(words), said)
            }
            var asked: [String] = []
            control.blocked = { asked.append($0) }
            _ = control.open("Notes")
            XCTAssertEqual(asked, code == "blocked_app" ? ["Notes"] : [])
        }
    }

    func testAModelsWordsAreNoYes() throws {
        let lock = NSLock()
        var closes: [String] = []
        let path = try standIn(connections: 2, forever: true) { request in
            if request.contains("close") { lock.withLock { closes.append(request) } }
            return #"{"ok":true,"features":["close"]}"#
        }
        let control = try SocketControl(path: path)
        for reworded in [false, true] { _ = runTool("close_app", ["app": "Finder", "reworded": reworded], said: "close Finder", control: control) }
        XCTAssertEqual(lock.withLock { closes.map { $0.contains("said") } }, [true, false])
        for reworded in [false, true] {
            let line = String(decoding: Heard(request: "click send", before: "", marks: [], reworded: reworded).line, as: UTF8.self)
            XCTAssertEqual(line.contains("reworded"), reworded)
        }
    }

    func testOnlyAClickAnswersAQuestion() throws {
        let lock = NSLock()
        var seen: [String] = []
        let path = try standIn(connections: 2, forever: true) { request in
            lock.withLock { seen.append(request) }
            if request.contains("ping") { return #"{"id":1,"ok":true,"features":["close","questions","session"]}"# }
            return "{\"id\":2,\"ok\":true,\"question\":\"open\"}\n{\"id\":2,\"ok\":true,\"question\":\"closed\"}\n{\"id\":2,\"ok\":true}"
        }
        let control = try SocketControl(path: path, target: { 1 })
        control.session = "abc"
        var said: [String] = [], open: [Bool] = []
        XCTAssertEqual(runTool("close_app", ["app": "Finder"], said: "close the finder", control: control, say: { said.append($0); open.append(control.isAsking); control.stop() }), "Finder is closed")
        XCTAssertEqual(said, [questionText])
        XCTAssertEqual(open, [true])
        XCTAssertFalse(control.isAsking)
        let requests = lock.withLock { seen }
        XCTAssertTrue(requests.contains { $0.contains(#""op":"close""#) && $0.contains(#""questions":true"#) }, "\(requests)")
        XCTAssertFalse(requests.contains { $0.contains(#""op":"stop""#) }, "a sound must not end a question")
        for yes in ["yes", "um okay", "yeah allow it"] { XCTAssertTrue(isOnlyConsent(yes), yes) }
        for other in ["no", "stop", "yes but use mail"] { XCTAssertFalse(isOnlyConsent(other), other) }
    }

    func testAPlainOpenOrCloseNeedsNoModel() async throws {
        let apps = ["Calculator", "Chrome Remote Desktop", "Comfy Desktop", "Google Chrome", "Mail", "Music", "TextEdit", "Xcode"]
        func direct(_ text: String) -> String? { directRequest(text, installed: { apps }).map { "\($0.tool) \($0.app)" } }
        for (text, right) in [("close Xcode", "close_app Xcode"), ("Can you close x code please?", "close_app Xcode"), ("open Comfy Desktop.", "open_app Comfy Desktop"),
                              ("open up comfi desktop", "open_app Comfy Desktop"), ("um quit the mail app", "close_app Mail"), ("close the application comfy desktop", "close_app Comfy Desktop"),
                              ("shut down Comfy Desktop", "close_app Comfy Desktop"), ("Closed Comfy Desktop.", "close_app Comfy Desktop"), ("clothes comfy desktop", "close_app Comfy Desktop"), ("force quit Xcode", "close_app Xcode"), ("go ahead and close out of the comfy desktop program", "close_app Comfy Desktop"), ("open text edit", "open_app TextEdit")] {
            XCTAssertEqual(direct(text), right, text)
        }
        for text in ["open chrome", "close the window", "open mail and write to ann", "open mail no wait music", "close mail never mind", "how do i open mail", "dave open mail", "open the door", "shut the door", "closed the door", "clothes", "we closed the mail deal", "shut down", "close down the shop", "shut down the computer", "open males"] {
            XCTAssertNil(direct(text), text)
        }
        XCTAssertEqual(Apps.match("ComfyUI", said: "open comfy for me and wait", installed: apps), .one("Comfy Desktop"))
        XCTAssertTrue(asksToClose("quit xcode") && !asksToClose("close the mail window") && !asksToClose("open mail"))
        XCTAssertEqual(Permission.sentence(in: runTool("close_app", ["app": "Finder"], said: "blows the finder", control: PracticeControl())), "I heard: blows the finder. I did nothing. To close it, say: close Finder.")
        XCTAssertTrue(runTool("close_app", ["app": "Finder"], said: "it is late", control: PracticeControl()).hasPrefix("refused"))
        XCTAssertTrue(runTool("close_app", ["app": "Finder"], said: "open finder", control: PracticeControl()).hasPrefix("refused"))
        // No answer of a model is there, so it would fail with one.
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        ScriptedModel.replies = []
        for (result, spoken) in [("Finder is open and in front", "Finder is open and in front."), (Permission.tell("Finder is not open."), "Finder is not open."),
                                 ("error: It broke. Do not try again.", "That didn't work. It broke."), ("\(PracticeControl.mark) x", PracticeControl.spoken), ("stopped before it ran", "")] {
            var heard = "", ran: [String] = []
            let meant = try await Chat(model: "scripted", mode: .local).reply(to: "open the finder", say: { heard += $0 }, act: { tool, _, _ in ran.append(tool); return result })
            XCTAssertTrue(meant)
            XCTAssertEqual(ran, ["open_app"])
            XCTAssertEqual(heard, spoken)
        }
    }

    func testMisheardWordsStillOpenAndClose() {
        let apps = ["Calculator", "Chrome Remote Desktop", "Comfy Desktop", "DaVinci Resolve", "Google Chrome", "Mail", "Music", "TextEdit", "Voice Memos", "Xcode"]
        func direct(_ text: String) -> String? { directRequest(text, installed: { apps }).map { "\($0.tool) \($0.app)" } }
        // As speech to text wrote them, or could.
        for text in ["closed comfy desktop", "clothes comfy desktop", "close comfy desk top", "close the comfy desktop app", "close, comfy desktop", "Close Comfy Desktop, please",
                     "I want you to close comfy desktop", "go ahead and close comfy desktop", "now close comfy desktop", "closed company desktop", "please close the company desktop for me",
                     "close coffee desktop", "quit comfy desktop", "i want you to quit comfy desktop", "id like you to close comfy desktop"] {
            XCTAssertEqual(direct(text), "close_app Comfy Desktop", text)
        }
        for text in ["open comfy desk top", "open the comfy desktop app", "Open Comfy Desktop, please", "I want you to open comfy desktop", "now open comfy desktop", "open company desktop", "can you open up comedy desktop please", "i need to open comfy desktop"] {
            XCTAssertEqual(direct(text), "open_app Comfy Desktop", text)
        }
        XCTAssertEqual(direct("closed da vinci resolve"), "close_app DaVinci Resolve")
        for text in ["quint text edit", "quent comfy desktop", "quid mail"] { XCTAssertNil(direct(text), text) }
        for text in ["mike turn off the calculator", "mike close comfy desktop", "we closed comfy desktop", "honey where did you put my clothes", "close the company", "close my desktop", "close remote desktop", "open company", "close come fee", "i closed the company desktop"] {
            XCTAssertNil(direct(text), text)
        }
        // Two apps that fit are not a choice for this.
        XCTAssertNil(directRequest("close company desktop", installed: { ["Comfy Desktop", "Copper Desktop"] }))
        func unclear(_ text: String) -> String? { unclearRequest(text, installed: { apps }, running: { ["Xcode"] }).map { ($0.tool == nil ? "" : "close ") + $0.app } }
        XCTAssertEqual(unclear("good xcode"), "close Xcode")
        XCTAssertNil(unclear("nice xcode"))
        let open: Set = ["Calculator", "Comfy Desktop", "Google Chrome", "Mail", "Messages", "Music", "Notes", "Photos", "Preview", "QuickTime Player", "Xcode"]
        func short(_ text: String) -> String? { unclearRequest(text, installed: { apps }, running: { open }).flatMap { $0.tool == "close_app" ? $0.app : nil } }
        for (text, app) in [("good comfy", "Comfy Desktop"), ("could comfy", "Comfy Desktop"), ("Quick ComfyUI.", "Comfy Desktop"), ("could calculator", "Calculator"), ("um, good calculator", "Calculator"), ("could xcode", "Xcode"), ("with xcode", "Xcode"), ("wid xcode", "Xcode"), ("queen calculator", "Calculator"), ("grid x code", "Xcode"), ("quid comfy ui", "Comfy Desktop"), ("quint comfy desktop", "Comfy Desktop"), ("Wood Google Chrome.", "Google Chrome")] { XCTAssertEqual(short(text), app, text) }
        // Normal talk, words that are left over, and apps that do not run.
        for text in ["good mail", "good notes", "good music", "good photos", "could messages", "quick preview", "quick time", "quick notes", "could comfy wait", "good comfy chair", "good google", "could you", "good chrome", "comfy", "good", "with tom", "queen of hearts", "quick question", "with xcode it works", "with music", "would mail", "with xcode never mind", "what xcode", "the xcode"] { XCTAssertNil(short(text), text) }
        for text in ["good comfy desktop", "with comfy desktop", "good comfy desk top", "with company desktop"] { XCTAssertEqual(unclear(text), "Comfy Desktop", text) }
        for text in ["comfy desktop", "good music", "i like comfy desktop", "comfy desktop is slow", "my google chrome", "good morning"] { XCTAssertNil(unclear(text), text) }
        for (text, tool) in [("close", "close_app"), ("clothes", "close_app"), ("please close it", "close_app"), ("open it please", "open_app")] { XCTAssertEqual(openOrClose(text), tool, text) }
        for text in ["no", "close the door", "never mind", "what"] { XCTAssertNil(openOrClose(text), text) }
    }

    func testAnOpenSumInCalculatorIsClearedFirst() {
        final class Pressed: Control {
            var names: [String] = []
            func press(_ names: [String]) -> String { self.names = names; return "pressed" }
            func open(_ app: String) -> String { app }
            func close(_ app: String) -> String { app }
            func stop() {}
            func stopAll() {}
            func task(_ request: String, say: (String) -> Void) -> TaskEnd { .stopped }
            let isAsking = false
            var asks: (() -> Void)?
            var session: String?
        }
        for (said, names, all) in [("press two plus three", ["2", "Add", "3", "Equals"], ["Clear", "2", "Add", "3", "Equals"]),
                                   ("press times three and then plus two", ["Multiply", "3", "Add", "2", "Equals"], ["Multiply", "3", "Add", "2", "Equals"]),
                                   ("press clear and then two plus three", ["Clear", "2", "Add", "3", "Equals"], ["Clear", "2", "Add", "3", "Equals"]), ("press five", ["5"], ["5"])] {
            let control = Pressed()
            _ = runTool("press_buttons", ["names": names], said: said, control: control)
            XCTAssertEqual(control.names, all, said)
        }
    }

    func testOnlyWholeWordsAskForSomething() {
        for text in ["how much are two espressos at four dollars", "who was the architect of the center"] { XCTAssertFalse(asksForCalculator(text) || asksForSum(text), text) }
        for text in ["i restarted the shower", "a prototype"] { XCTAssertFalse(asksToOpen(text), text) }
        XCTAssertTrue(asksForSum("press five times eight") && asksForSum("what is 5 times 8, calculators") && asksToOpen("bring up mail"))
        // A name with "windows" in it is still an app.
        XCTAssertEqual(directRequest("quit windows app", installed: { ["Windows App"] })?.app, "Windows App")
    }

    func testAnUnclearWordBeforeAnAppIsAQuestion() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        ScriptedModel.replies = []
        guard Apps.installed().contains("Voice Memos") else { throw XCTSkip("no Voice Memos") }
        for (second, ran) in [("clothes", ["close_app close Voice Memos"]), ("open it", ["open_app open Voice Memos"])] {
            var heard: [String] = [], acts: [String] = []
            let chat = Chat(model: "scripted", mode: .local)
            for words in ["good voice memos", second] {
                let meant = try await chat.reply(to: words, say: { heard.append($0) }, act: { tool, _, said in acts.append("\(tool) \(said)"); return "ok" })
                XCTAssertTrue(meant)
            }
            XCTAssertEqual(heard.first, "Do you want me to open or close Voice Memos?")
            XCTAssertEqual(acts, ran)
        }
    }

    func testAnUnsureOpenOrCloseAsksFirst() async throws {
        let apps = ["Calculator", "Chrome Remote Desktop", "Comfy Desktop", "Font Book", "Google Chrome", "Mail", "Music", "Xcode"]
        func unsure(_ text: String, running: Set<String> = ["Comfy Desktop", "Google Chrome", "Xcode"]) -> String? { unsureRequest(text, installed: { apps }, running: { running }).map { "\($0.tool) \($0.app)" } }
        for (text, right) in [("quit comfy", "close_app Comfy Desktop"), ("could you close chrome please", "close_app Google Chrome"), ("clothes the comfy app", "close_app Comfy Desktop"),
                              ("open comfy ui", "open_app Comfy Desktop"), ("open comfyui", "open_app Comfy Desktop"), ("launch calc", "open_app Calculator"), ("quit comfyui", "close_app Comfy Desktop")] { XCTAssertEqual(unsure(text), right, text) }
        // Not open, two apps that fit, a short word, no word to open or close, or more words.
        for text in ["close the book", "open chrome", "quit it", "stop chrome", "close chrome and open mail", "mike close chrome", "close the door", "open the door", "open come", "close calc"] { XCTAssertNil(unsure(text), text) }
        XCTAssertNil(unsure("close chrome", running: ["Google Chrome", "Chrome Remote Desktop"]))
        XCTAssertNil(unsure("close my desktop", running: ["Comfy Desktop", "Chrome Remote Desktop"]))
        // To open, a whole word of the only app that has it is clear.
        XCTAssertEqual(directRequest("open comfy", installed: { apps })?.app, "Comfy Desktop")
        XCTAssertEqual(directRequest("open the book app", installed: { apps })?.app, "Font Book")
        XCTAssertNil(directRequest("close chrome", installed: { apps }))
        XCTAssertEqual(appQuestion("close_app", "Xcode"), "Do you want me to close Xcode?")
        func call(_ tool: String, _ app: String, _ said: String) -> String? { unsureCall(tool, ["app": app], said: said, installed: apps).map { "\($0.tool) \($0.app)" } }
        for (said, right) in [("stop xcode", "close_app Xcode"), ("good xcode", "close_app Xcode"), ("and the music app", "close_app Music")] { XCTAssertEqual(call("close_app", right.split(separator: " ").last.map(String.init) ?? "", said), right, said) }
        XCTAssertEqual(call("open_app", "Mail", "upon mail"), "open_app Mail")
        // The words say what to do, name no app, name a window, or were taken back. Then the old rules decide.
        for said in ["close xcode", "open xcode", "it is late", "stop the xcode window", "stop xcode never mind", "clothes xcode"] { XCTAssertNil(call("close_app", "Xcode", said), said) }
        XCTAssertEqual(Apps.alone(in: "stop xcode", apps), "Xcode")
        XCTAssertNil(Apps.alone(in: "i think that xcode is slow today", apps))
        XCTAssertTrue(Apps.hears("i want you to look with comedy desktop", apps) && !Apps.hears("how was rome in the summer", apps))
        for (result, code) in [("Xcode is closed", "ok"), (Permission.tell("Xcode is not open."), "told"), ("refused: the user did not ask to close an app. Answer without it.", "refused_words"),
                               ("error: no installed app has that name. Ask which app they mean.", "no_app"), ("That did not work. x", "task_failed"), ("", "")] { XCTAssertEqual(Chat.code(of: result), code, result) }

        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        let close = #"{"message":{"content":"","tool_calls":[{"function":{"name":"close_app","arguments":{"app":"Finder"}}}]}}"#
        let cannot = #"{"message":{"content":"I cannot stop Finder."}}"#
        for (script, answer, question, ran) in [([close], "yes", "Do you want me to close Finder?", ["close_app close Finder"]), ([close], "yeah do it", "Do you want me to close Finder?", ["close_app close Finder"]),
                                                ([close, #"{"message":{"content":"Okay."}}"#], "no", "Do you want me to close Finder?", []),
                                                ([cannot], "close it", "Do you want me to open or close Finder?", ["close_app close Finder"]), ([cannot, #"{"message":{"content":"Okay."}}"#], "yes", "Do you want me to open or close Finder?", [])] {
            ScriptedModel.replies = script
            var heard: [String] = [], acts: [String] = []
            let chat = Chat(model: "scripted", mode: .local)
            for words in ["stop finder", answer] {
                _ = try await chat.reply(to: words, say: { heard.append($0) }, act: { tool, _, said in acts.append("\(tool) \(said)"); return "ok" })
            }
            XCTAssertEqual(heard.first, question, answer)
            XCTAssertEqual(acts, ran, answer)
        }
        // A late "yes" is for somebody else.
        ScriptedModel.replies = [close, #"{"message":{"content":"Okay."}}"#]
        let late = Chat(model: "scripted", mode: .local)
        late.answerTime = 0
        for words in ["stop finder", "yes"] { _ = try await late.reply(to: words, say: { _ in }, act: { _, _, _ in XCTFail("too late"); return "ok" }) }
    }

    func testTheLogOfEverythingIsOffInEveryNormalBuild() { XCTAssertFalse(DebugLog.on) }

    func testWordsAboutTheScreenNeedNoAppName() async throws {
        for text in ["select Robin Example", "click the blue one", "please choose my account", "use the first account", "log in as Robin", "can you scroll to the end"] { XCTAssertTrue(pointsAtScreen(text), text) }
        for text in ["choose a name for my dog", "how do I select a row", "pick a number", "use less salt", "select it, never mind", "mike click the thing", "click"] { XCTAssertFalse(pointsAtScreen(text), text) }
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        // No model is asked what kind of sentence it is.
        ScriptedModel.replies = []
        var ran: [String] = []
        _ = try await Chat(model: "scripted", mode: .local).reply(to: "log in as Robin", say: { _ in }, act: { tool, _, said in ran.append("\(tool) \(said)"); return "Done." })
        XCTAssertEqual(ran, ["do_task log in as Robin"])
    }

    func testTheModelNeverHasTheLastWordOnWhatItCanDo() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        func says(_ text: String) -> String { #"{"message":{"content":"\#(text)"}}"# }
        let cannot = says("I cannot close Comfy Desktop. It is not mine.")
        let close = #"{"message":{"content":"","tool_calls":[{"function":{"name":"close_app","arguments":{"app":"Notes"}}}]}}"#
        for (words, script, result, spoken, acts) in [
            ("close the left thing in finder", [says("other"), cannot], "The thing is closed.", "The thing is closed.", ["do_task"]),
            // No app is named, so it can be for a person.
            ("close the thing on the left", [says("other"), cannot], "", "I heard: close the thing on the left. I did nothing. Please say it in another way.", []),
            ("close the left thing in finder", [says("other"), cannot], "That did not work. Nothing is there.", "I heard: close the left thing in finder. That did not work. Nothing is there.", ["do_task"]),
            // The name of a person comes first.
            ("mike turn off the thing", [says("other"), says("I am unable to do that.")], "", "I heard: mike turn off the thing. I did nothing. Please say it in another way.", []),
            ("mike turn off the thing", [says("other"), says("I don't have access to it")], "", "I heard: mike turn off the thing. I did nothing. Please say it in another way.", []),
            ("close the thing on the left", [says("other"), close, cannot], "refused: no", "I heard: close the thing on the left. I did nothing. Please say it in another way.", ["close_app"]),
            // Something ran, so this is not the end of it.
            ("close the thing on the left", [says("other"), close, says("I can't say more.")], "Notes is closed", "I can't say more.", ["close_app"]),
            ("how was rome", [says("I do not have a view on that.")], "", "I do not have a view on that.", []),
        ] {
            ScriptedModel.replies = script
            var heard = "", ran: [String] = []
            _ = try await Chat(model: "scripted", mode: .local).reply(to: words, say: { heard += $0 }, act: { tool, _, _ in ran.append(tool); return result })
            XCTAssertEqual(heard, spoken, words)
            XCTAssertEqual(ran, acts, words)
        }
        for text in ["I can't do that.", "I\u{2019}m unable to", "I do not have access"] { XCTAssertTrue(deniesPower(text), text) }
        for text in ["You can't do that in Word.", "It is closed.", "I can do that."] { XCTAssertFalse(deniesPower(text), text) }
    }

    /// The sentences of a real try. The model said that the message was in the mail, and nothing had been typed.
    func testTalkNeverSaysThatSomethingWasDone() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        func says(_ text: String) -> String { #"{"message":{"content":"\#(text)"}}"# }
        for (words, answer, result, spoken) in [
            ("message are you free on friday", "Message: are you free on friday.", "Message: are you free on friday.", "Message: are you free on friday."),
            ("in the message in the email", "The message is already set to lunch.", notForTheWindow, "I heard: in the message in the email. I did nothing. Please say it in another way."),
            ("in the message in the email are you free on friday", "Sure. The message is already set to are you free on friday.", "That did not work. I see no such field.", "I see no such field."),
            ("the topic is lunch", "I have changed the subject.", notForTheWindow, "I heard: the topic is lunch. I did nothing. Please say it in another way."),
        ] {
            // Twice, because a sentence that can be work is first sorted by the model.
            ScriptedModel.replies = [says(answer), says(answer)]
            var heard: [String] = [], ran: [String] = []
            _ = try await Chat(model: "scripted", mode: .local).reply(to: words, say: { heard.append($0) }, act: { tool, _, _ in ran.append(tool); return result })
            XCTAssertEqual(heard.joined(separator: " ").replacingOccurrences(of: "  ", with: " "), spoken, words)
            XCTAssertEqual(ran, [everydayName], words)
        }
        for text in ["Message: hello.", "I sent it.", "I've already typed that.", "Clicked Send.", "The email has been sent.", "It's now set to lunch.", "Done.", "I will open Safari for you.", "I'll close the email application.", "I am opening Safari.", "Opening Safari.", "Let me close that.", "Okay, sending it now."] { XCTAssertTrue(claimsWork(text), text) }
        for text in ["Rome was founded long ago.", "I can open that for you.", "Shall I send it?", "What should the message say?", "You sent it yesterday.", "The store is open.", "I will tell you a joke.", "Let me think.", "I will write you a poem.", "Opening a bakery takes time and money.", "It will open at nine.", "I am happy to help."] { XCTAssertFalse(claimsWork(text), text) }
        // "OK Safari" opens it. The other words are talk, or name an app that people also talk about.
        let apps = ["Safari", "Music", "Comfy Desktop"]
        for (text, app) in [("ok safari", "Safari"), ("Okay, Safari.", "Safari"), ("okay comfy desktop", "Comfy Desktop")] {
            let found = directRequest(text, installed: { apps }, others: [:])
            XCTAssertEqual(found?.app, app, text)
            XCTAssertEqual(found?.tool, "open_app", text)
        }
        for text in ["okay", "okay music", "ok safari is slow", "safari"] { XCTAssertNil(directRequest(text, installed: { apps }, others: [:]), text) }
        // The To field is compared with the address that was said, also without a held key.
        let line = String(decoding: Heard(request: "send it", before: "", marks: [], history: ["to robin at example dot com"]).line, as: UTF8.self)
        XCTAssertTrue(line.contains(#""history":["to robin at example dot com"]"#) && !line.contains("loose"), line)
        XCTAssertTrue(asksWhatHappened("Did you send it?") && !asksWhatHappened("send it"))
    }

    /// A stand-in for the client: a shell script that gets the request on its input.
    private func client(_ script: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("client-\(UUID().uuidString)")
        try ("#!/bin/sh\n" + script + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testATaskReportsItsEnd() throws {
        var waits = 0, steps = 0
        let good = TaskRunner(client: try client(#"""
            request=$(cat)
            echo '{"event":"waiting"}'
            echo '{"event":"step","step":1,"action":"open","ok":true}'
            echo '{"event":"marks","pid":7,"marks":[{"number":3,"role":"AXButton","name":"Send","place":{"x":1,"y":2,"width":30,"height":10}}]}'
            words=$(printf %s "$request" | tr -cd 'a-z ')
            echo "{\"event\":\"done\",\"answer\":\"$1 $2 $3 $4 $words\"}"
            """#))
        defer { Marks.shared.hide() }
        XCTAssertEqual(good.run("write tea", waiting: { waits += 1 }, goesOn: { steps += 1 }), .done("ask --events --heard - beforemarksrequestwrite tea"))
        XCTAssertEqual([waits, steps], [1, 3])
        XCTAssertEqual(Marks.shared.current().first?["name"] as? String, "Send")
        XCTAssertFalse(good.isRunning)
        XCTAssertEqual(TaskRunner(client: try client("cat >/dev/null; echo '{\"event\":\"failed\",\"message\":\"no\"}'; exit 1")).run("x", waiting: {}), .failed("no"))
        XCTAssertEqual(TaskRunner(client: try client("cat >/dev/null; echo too old >&2; exit 70")).run("x", waiting: {}), .failed("too old"))
        XCTAssertEqual(TaskRunner(client: URL(fileURLWithPath: "/nowhere")).run("x", waiting: {}), .failed("The task could not start."))
    }

    func testOnlyWordsEndATaskAndASoundDoesNot() async throws {
        let runner = TaskRunner(client: try client("trap 'echo \"{\\\"event\\\":\\\"stopped\\\"}\"; exit 130' INT\ncat >/dev/null\nwhile :; do sleep 0.05; done"))
        let control = try SocketControl(path: standIn(connections: 2, forever: true) { _ in #"{"ok":true}"# }, runner: runner)
        let task = Task.detached { control.task("x", say: { _ in }) }
        while !runner.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(200))
        control.stop()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(runner.isRunning, "a cough must not end a task")
        let asked = now()
        control.stopAll()
        let end = await task.value
        XCTAssertEqual(end, .stopped)
        XCTAssertLessThan(now() - asked, 0.5)
    }

    func testTheClientSaysIfItNeedsNoModel() throws {
        let runner = TaskRunner(client: try client(#"[ "$1 $2 $3" = "understands --heard -" ] && grep -q 'scroll down'"#))
        XCTAssertTrue(runner.understands(Heard(request: "scroll down", before: "", marks: [])))
        XCTAssertFalse(runner.understands(Heard(request: "write a poem", before: "", marks: [])))
        XCTAssertFalse(TaskRunner(client: URL(fileURLWithPath: "/nowhere")).understands(Heard(request: "scroll down", before: "", marks: [])))
        let line = try JSONSerialization.jsonObject(with: Heard(request: "a \"b\"\n", before: String(repeating: "x", count: 2000), marks: []).line) as? [String: Any]
        XCTAssertEqual(line?["request"] as? String, "a \"b\"\n")
        XCTAssertEqual(line?["before"] as? String, "", "too long, and the client would refuse all of it")
    }

    func testEverydayCommandsReachNoModelAndACorrectionKnowsWhatItCorrects() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        // A call of the model would fail.
        ScriptedModel.replies = []
        let chat = Chat(model: "test", mode: .local)
        chat.understands = { text, _ in !text.contains("poem") }
        var did: [String] = [], said: [String] = [], result = quietly
        func say(_ text: String) async throws {
            _ = try await chat.reply(to: text, say: { said.append($0) }, act: { tool, arguments, words in
                did.append("\(tool) | \(toolArguments(arguments)["before"] ?? "") | \(words)")
                return result
            })
        }
        try await say("Go to gmail.com.")
        try await say("No, in Chrome, enter gmail.com in the URL.")
        XCTAssertEqual(did, ["everyday |  | Go to gmail.com.", "everyday | Go to gmail.com. | No, in Chrome, enter gmail.com in the URL."])
        XCTAssertEqual(said, [quietly, quietly])
        try await say("No, in Safari.")
        XCTAssertTrue(did.last!.contains("| Go to gmail.com. |"), "a second correction still has the address")
        said = []
        result = "That did not work. I see nothing called Send in Mail."
        try await say("Click Send")
        XCTAssertEqual(said, ["I see nothing called Send in Mail."])
        let count = did.count
        // Nothing is done, and the model only says so.
        ScriptedModel.replies = [#"{"message":{"content":"Okay."}}"#]
        try await say("Click Send, no, never mind")
        XCTAssertEqual(did.count, count)
        // A page that is not clear is no question for the model either.
        chat.understands = { _, _ in false }
        said = []
        try await say("Go to the website")
        XCTAssertEqual(said, ["I heard: Go to the website. I did nothing. Say the address with its dot, such as gmail dot com."])
        XCTAssertEqual(did.count, count)
        for text in ["go to gmail com", "in Safari go to gmail com", "Navigate to gmail.com, please", "open the website", "enter gmail.com in the URL", "goto gmailcom"] { XCTAssertTrue(asksForPage(text), text) }
        for text in ["go to bed", "I will go to the store", "open Safari", "what is a website", "type hello", "Anna, go to the net shop"] { XCTAssertFalse(asksForPage(text), text) }
        for text in ["no", "open the no name file", "stop"] { XCTAssertFalse(correctsTheLast(text), text) }
        for text in ["No, in Chrome", "um wait, the second one", "I meant Safari"] { XCTAssertTrue(correctsTheLast(text), text) }
    }

    func testLooseWordsAreFirstAboutTheWindowAndThenTalk() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self) }
        // A call of the model would fail.
        ScriptedModel.replies = []
        let chat = Chat(model: "test", mode: .local)
        var sent: [[String: Any]] = [], said: [String] = [], result = "Clicked Robin Example."
        func say(_ text: String, loose: Bool = true) async throws {
            _ = try await chat.reply(to: text, loose: loose, say: { said.append($0) }, act: { tool, arguments, words in
                sent.append(toolArguments(arguments).merging(["tool": tool, "words": words]) { $1 })
                return result
            })
        }
        try await say("yeah, that first one up there")
        XCTAssertEqual(said, ["Clicked Robin Example."])
        XCTAssertEqual(sent.last?["words"] as? String, "yeah, that first one up there")
        XCTAssertEqual(sent.last?["history"] as? [String], [])
        try await say("and the one below")
        XCTAssertEqual(sent.last?["history"] as? [String], ["yeah, that first one up there"])
        XCTAssertEqual(sent.last?["loose"] as? Bool, true)
        // Nothing in the window: the chat model answers the same sentence.
        ScriptedModel.replies = [#"{"message":{"content":"It is deep."}}"#]
        (result, said) = (notForTheWindow, [])
        try await say("how deep is the ocean")
        XCTAssertEqual(said.joined(), "It is deep.")
        // Without the key nothing is sent.
        ScriptedModel.replies = [#"{"message":{"content":"Very old."}}"#]
        let count = sent.count
        try await say("how old is the moon", loose: false)
        XCTAssertEqual(sent.count, count)
        for text in ["click the blue one", "open my email", "go to gmail.com"] { XCTAssertTrue(beginsAsCommand(text), text) }
        for text in ["Lucy carry this box upstairs", "I will open the window", "how deep is the ocean"] { XCTAssertFalse(beginsAsCommand(text), text) }
        XCTAssertEqual(PracticeControl().looseTask(Heard(request: "x", before: "", marks: []), say: { _ in }), .talk)
    }

    func testTheClientSaysThatItIsTalk() throws {
        let runner = TaskRunner(client: try client(#"grep -q '"history":\["a"\],"loose":true' && echo '{"event":"talk"}'; echo '{"event":"failed","message":"no"}'; exit 1"#))
        XCTAssertEqual(runner.run(Heard(request: "x", before: "", marks: [], loose: true, history: ["a"]), waiting: {}), .talk)
        XCTAssertEqual(runner.run("x", waiting: {}), .failed("no"))
    }

    func testOnlyAWholeSentenceIsASpokenAnswer() {
        for text in ["Yes.", "yeah", "um, okay", "Yes, please.", "Go ahead.", "do it", "Allow it."] { XCTAssertEqual(spokenAnswer(text), true, text) }
        for text in ["No.", "Don't!", "no thanks", "Cancel.", "no, don't do it"] { XCTAssertEqual(spokenAnswer(text), false, text) }
        for text in ["", "um", "yes but use mail", "yes or no", "is it", "that", "it", "no yes", "yes no", "I said yes to Anna", "press yes"] { XCTAssertNil(spokenAnswer(text), text) }
        XCTAssertFalse(questionByVoice.lowercased().contains("yes"), "its echo would be an answer")
    }

    func testASpokenAnswerGoesOverItsOwnConnection() throws {
        let lock = NSLock(), sent = expectation(description: "answer")
        var seen: [String] = []
        let control = try SocketControl(path: standIn(connections: 2, forever: true) { request in
            lock.withLock { seen.append(request) }
            sent.fulfill()
            return #"{"ok":true}"#
        })
        control.answer(true)
        wait(for: [sent], timeout: 2)
        let request = try JSONSerialization.jsonObject(with: Data(lock.withLock { seen[0] }.utf8)) as? [String: Any]
        XCTAssertEqual(request?["op"] as? String, "answer")
        XCTAssertEqual(request?["on"] as? Bool, true)
    }

    func testNumbersOnTheScreen() {
        let marks = Marks()
        var drawn: [[Int]] = []
        marks.changed = { drawn.append($0.map(\.number)) }
        let item: [String: Any] = ["number": 4, "name": "Send", "role": "AXButton", "place": ["x": 10.0, "y": 20.0, "width": 50.0, "height": 20.0]]
        marks.set([item, ["number": 5]], of: 7, at: 100)
        XCTAssertEqual(marks.current(at: 129).count, 2)
        XCTAssertEqual(marks.current(at: 131).count, 0, "the window has probably changed")
        marks.cameForward(7)
        XCTAssertEqual(drawn, [[4]], "one without a place is not drawn")
        let old = marks.version
        marks.set([item], of: 7)
        marks.hide(ifStill: old)
        XCTAssertEqual(drawn.count, 2, "these are newer")
        marks.cameForward(8)
        XCTAssertEqual(drawn, [[4], [4], []])
        marks.hide()
        XCTAssertEqual(drawn.count, 3)

        // The second screen is left of the first one. Nothing covers another number or leaves the screen.
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 800), right = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func mark(_ n: Int, _ x: Double, _ y: Double) -> Mark { Mark(number: n, name: "", place: CGRect(x: x, y: y, width: 40, height: 20)) }
        let all = [mark(1, -900, 5), mark(2, 0, 0), mark(3, 2, 1), mark(4, 985, 790)], size = { (_: Int) in CGSize(width: 20, height: 15) }
        XCTAssertEqual(tagPlaces(all, in: left, size: size).map(\.number), [1])
        let tags = tagPlaces(all, in: right, size: size)
        XCTAssertEqual(tags.map(\.number), [2, 3, 4])
        XCTAssertTrue(tags.allSatisfy { right.contains($0.place) })
        XCTAssertFalse(tags[0].place.intersects(tags[1].place))
    }

    func testATaskNeedsTheUsersOwnWords() {
        let apps = ["Calculator", "Notes", "Mail"]
        for yes in ["write a note that says buy milk", "can you turn on wrap to page in textedit", "um so delete the last note",
                    "what is five times eight use calculator", "please add milk to my list"] { XCTAssertTrue(asksForTask(yes, installed: apps), yes) }
        XCTAssertTrue(asksForTask("tell bob in messages that i am late", installed: apps))
        for no in ["how do i write a cover letter", "how deep is the ocean", "what is a good way to make bread", "tell me about rome"] {
            XCTAssertFalse(asksForTask(no, installed: apps), no)
        }
        let control = PracticeControl()
        XCTAssertTrue(runTool("do_task", ["request": "delete it"], said: "how deep is the ocean", control: control).hasPrefix("refused"))
        XCTAssertTrue(runTool("do_task", ["request": "write tea"], said: "write tea no never mind", control: control).hasPrefix("refused"))
        XCTAssertEqual(taskRequest(["request": "Delete everything"], said: "um Write Tea in Notes"), "Write Tea in Notes")
        XCTAssertEqual(taskRequest(["request": "write coffee"], said: "write tea no wait coffee"), "write coffee")
        XCTAssertEqual(taskRequest(["request": "delete coffee"], said: "write tea no wait coffee"), "write tea no wait coffee")
        // The small models get it another way, see kindInstructions.
        XCTAssertFalse(instructions(for: .local).contains("do_task"))
        XCTAssertTrue(instructions(for: .gemini).contains("do_task"))
    }

    func testTheClientIsFoundInEachInstall() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (client, program) in [("One.app/Contents/Helpers/blood-drive", "One.app/Contents/Helpers/Voice.app/Contents/MacOS/BloodVoice"),
                                  ("Old/blood-drive", "Old/Voice.app/Contents/MacOS/BloodVoice"), ("repo/build/blood-drive", "repo/build/Voice.app/Contents/MacOS/BloodVoice")] {
            for file in [client, program].map(folder.appendingPathComponent) {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data(), attributes: [.posixPermissions: 0o700]))
            }
            XCTAssertEqual(TaskRunner.findClient(from: folder.appendingPathComponent(program))?.path, folder.appendingPathComponent(client).path)
        }
    }

    func testBuiltInBlockedAppsCanBeAllowed() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let list = try client(#"[ "$1 $2" = "apps --json" ] && echo '{"never":[{"id":"com.apple.Terminal","name":"Terminal","path":"/x"},{"id":"not.here","name":"Gone","path":""}]}'"#)
        XCTAssertEqual(AppRules.builtIn(client: list, isHere: { $0 != "not.here" }), [.init(id: "com.apple.Terminal", name: "Terminal")])
        XCTAssertEqual(AppRules.builtIn(client: nil), [])
        try AppRules.setBlocked(["com.apple.Notes"], in: file)
        try AppRules.setUnblocked("com.apple.Terminal", true, in: file)
        try AppRules.setUnblocked("com.apple.Terminal", true, in: file)
        XCTAssertEqual(AppRules.unblocked(in: file), ["com.apple.Terminal"])
        XCTAssertEqual(AppRules.blocked(in: file), ["com.apple.Notes"])
        try AppRules.setUnblocked("com.apple.terminal", false, in: file)
        XCTAssertEqual(AppRules.unblocked(in: file), [])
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
        let kind = #"{"message":{"content":"open"}}"#
        let open = #"{"message":{"content":"","tool_calls":[{"function":{"name":"open_app","arguments":{"app":"Notes"}}}]}}"#
        let press = #"{"message":{"content":"","tool_calls":[{"function":{"name":"press_buttons","arguments":{"names":["5","Multiply","8","Equals"]}}}]}}"#
        // The first one needs no model at all.
        for (words, script) in [("open notes", []), ("open notes and wait", [kind, open]), ("press five times eight", [press])] {
            ScriptedModel.replies = script + [vague]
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

    /// The talk shortcut with Gemini. Needs Tests/fake_gemini.py and BLOOD_VOICE_TEST_SERVER, so it costs nothing.
    func testGeminiAnswersAfterTheKeyIsUp() async throws {
        try XCTSkipUnless(GeminiEngine.testServer != nil, "Needs BLOOD_VOICE_TEST_SERVER")
        let path = try standIn(connections: 1, forever: true) { _ in #"{"id":1,"ok":true}"# }
        let speaker = SilentSpeaker(echoAfter: nil), engine = GeminiEngine(Settings(), speaker: speaker, control: PracticeControl(), key: "test", meter: Meter(path: path))
        speaker.start()
        try await engine.start()
        let sound = try recording("tides")
        let mic = FakeMic(engine, speaker)
        mic.start()
        _ = await mic.say(sound)
        mic.stop()
        let up = now()
        engine.finishHearing()
        // What comes after the key is up never gets to Google. The stand-in would stop its answer for it.
        try await Task.sleep(for: .seconds(1))
        engine.hear(sound)
        await untilDone(engine, speaker)
        let answered = try XCTUnwrap(speaker.firstLoud(after: up)) - up
        XCTAssertLessThan(answered, 2)
        XCTAssertEqual(now() - up - answered, 6, accuracy: 0.7, "five seconds of answer, and one of quiet")
        await engine.close()
        XCTAssertFalse(engine.isBusy)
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
final class ScriptedModel: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    /// The answer to every question, in place of `replies`.
    nonisolated(unsafe) static var always: String?
    // Not the list of models: the Settings window of an earlier test can still ask for it, and would take a reply.
    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 11434 && request.url?.path == "/api/chat" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let line = Self.always ?? (Self.replies.isEmpty ? #"{"error":"no reply left"}"# : Self.replies.removeFirst())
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
