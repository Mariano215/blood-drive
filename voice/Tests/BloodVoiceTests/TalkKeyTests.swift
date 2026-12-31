import AppKit
import AudioCommon
import AVFoundation
import XCTest
@testable import BloodVoice

/// The talk shortcut, without a key press, a microphone or a sound.
final class TalkKeyTests: XCTestCase {
    func testAShortPressStartsAndEnds() {
        var key = TalkKey()
        XCTAssertEqual(key.down(at: 0, .off), .start)
        XCTAssertEqual(key.up(at: 0.2, .starting), .fresh)
        XCTAssertEqual(key.down(at: 5, .on), .stop)
        XCTAssertEqual(key.up(at: 9, .off), .nothing, "a long press that ended a talk starts and ends nothing else")
        XCTAssertEqual(key.down(at: 10, .off), .start)
        XCTAssertEqual(key.up(at: 10.3, .on), .fresh, "it can listen before a short press is over")
        XCTAssertEqual(key.down(at: 10.6, .starting), .stop)
    }

    func testALongPressLastsAsLongAsTheKeyIsDown() {
        var key = TalkKey()
        XCTAssertEqual(key.down(at: 0, .off), .start)
        for i in 1...20 { XCTAssertEqual(key.down(at: Double(i) / 10, .on), .nothing, "a repeat of the key is no new press") }
        XCTAssertEqual(key.up(at: 3, .on), .finish)
        XCTAssertEqual(key.up(at: 3.1, .on), .nothing)
        // Again while it answers.
        XCTAssertEqual(key.down(at: 4, .answering), .again)
        XCTAssertEqual(key.up(at: 6, .on), .finish)
        // A short press then is a new talk that stays on.
        XCTAssertEqual(key.down(at: 7, .answering), .again)
        XCTAssertEqual(key.up(at: 7.1, .starting), .fresh)
    }

    func testTheMicrophoneNeverGoesOnAfterTheKeyIsUp() {
        var key = TalkKey()
        XCTAssertEqual(key.down(at: 0, .off), .start)
        XCTAssertEqual(key.up(at: 1.5, .starting), .tooShort)
        // Control+Option+Escape during a long press.
        XCTAssertEqual(key.down(at: 2, .off), .start)
        XCTAssertEqual(key.up(at: 4, .off), .nothing)
    }

    /// Renders to memory, so it uses no microphone. The start takes as long as on a slow Mac, and sound comes during all of it.
    func testNoSoundOfASlowStartCountsAfterTheKeyIsUp() throws {
        final class SlowEngine: AVAudioEngine {
            override func start() throws {
                try super.start()
                let out = AVAudioPCMBuffer(pcmFormat: manualRenderingFormat, frameCapacity: 4096)!
                for _ in 0..<60 { _ = try renderOffline(4096, to: out); usleep(20_000) }
            }
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        sound.frameLength = 4096
        for i in 0..<4096 { sound.floatChannelData![0][i] = sin(Float(i) / 10) / 2 }
        for letsGo in [false, true] {
            var rendered = 0
            let audio = LiveAudio(makeEngine: {
                let engine = SlowEngine()
                try! engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
                XCTAssertTrue(engine.inputNode.setManualRenderingInputPCMFormat(format) { _ in rendered += 1; return sound.audioBufferList })
                return engine
            })
            let lock = NSLock()
            var heard: [Double] = []
            // The engine takes the microphone only if something uses it.
            audio.engine.connect(audio.engine.inputNode, to: audio.engine.mainMixerNode, format: format)
            let began = now(), up = began + 0.4
            if letsGo { DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { audio.giveUp() } }
            let result = Result { try audio.start { _ in lock.withLock { heard.append(now()) } } }
            let took = now() - began
            usleep(300_000)
            let times = lock.withLock { heard }
            print("SLOW START | lets go: \(letsGo) | start took \(took) s | \(rendered) pieces came | \(times.count) were heard, the last after \((times.last ?? began) - began) s")
            XCTAssertGreaterThan(took, 1.2)
            XCTAssertGreaterThan(rendered, 50)
            XCTAssertGreaterThan(times.count, 5, "the sound does come during the start")
            if letsGo {
                XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
                XCTAssertFalse(audio.engine.isRunning)
                XCTAssertTrue(times.allSatisfy { $0 < up + 0.03 })
            } else {
                XCTAssertNoThrow(try result.get())
                XCTAssertGreaterThan(try XCTUnwrap(times.last), up + 0.3)
            }
            audio.stop()
        }
    }

    /// Needs the speech models. The whole request is in the line already when the talk ends.
    func testNothingStartsAfterTheTalkIsClosed() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_HEAR"] == "ear", "Needs BLOOD_VOICE_HEAR=ear")
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self); ScriptedModel.always = nil }
        ScriptedModel.always = #"{"message":{"content":"[skip]"}}"#
        let sound = try speech("Open Calculator.") + [Float](repeating: 0, count: micRate)
        for closes in [false, true] {
            let speaker = SilentSpeaker(echoAfter: nil), control = NotedControl()
            speaker.start()
            let engine = LocalEngine(Settings(), speaker: speaker, control: control)
            try await engine.start()
            while engine.isLoading { try await Task.sleep(for: .milliseconds(10)) }
            for from in stride(from: 0, to: sound.count, by: 320) { engine.hear(Array(sound[from..<min(from + 320, sound.count)])) }
            if closes { await engine.close() }
            try await Task.sleep(for: .seconds(2))
            XCTAssertEqual(control.take(), closes ? [] : ["open Calculator"])
            if !closes { await engine.close() }
        }
    }

    func testAConversationIsKeptForOneMinute() {
        final class Talk {}
        var kept = KeptTalk<Talk>()
        weak var gone: Talk?
        do { let talk = Talk(); gone = talk; kept.keep(talk, llm: "a", at: 100) }
        kept.forgetOld(at: 159)
        XCTAssertNotNil(gone)
        kept.forgetOld(at: 160)
        XCTAssertNil(gone, "nothing of it stays in memory")
        for (llm, time, goesOn) in [("a", 159.0, true), ("b", 101, false), ("a", 160, false)] {
            kept.keep(Talk(), llm: "a", at: 100)
            XCTAssertEqual(kept.take(llm: llm, at: time) != nil, goesOn)
            XCTAssertTrue(kept.isEmpty, "only the next talk can take it")
        }
        kept.keep(Talk(), llm: "a", at: 100)
        kept.forget()
        XCTAssertNil(kept.take(llm: "a", at: 101))
    }

    /// What the model gets in the next talk, after requests that ended in different ways.
    func testARequestThatWasStoppedOrRefusedIsForgotten() async throws {
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self); ScriptedModel.always = nil }
        ScriptedModel.always = #"{"message":{"content":"Fine."}}"#
        let chat = Chat(model: "scripted", mode: .local)
        for (text, result) in [("how are you", ""), ("open calculator", "stopped before it ran"), ("open font book", "Font Book is open and in front"), ("open chess", "refused: the user said no"), ("open safari", Permission.tell("Safari is not allowed."))] {
            _ = try await chat.reply(to: text, say: { _ in }, act: { _, _, _ in result })
        }
        chat.forgetUndone()
        XCTAssertEqual(chat.requests, ["how are you", "open font book"])
        // One that is cut in the middle.
        let cut = Task { try await chat.reply(to: "open chess", say: { _ in }, act: { _, _, _ in usleep(200_000); return "Chess is open and in front" }) }
        try await Task.sleep(for: .milliseconds(100))
        cut.cancel()
        _ = try? await cut.value
        chat.forgetUndone()
        XCTAssertEqual(chat.requests, ["how are you", "open font book"])
        // Cut while it speaks. Only what asked for nothing to be done stays.
        for (text, stays) in [("tell me about rome", true), ("write a letter in font book", false), ("open the garage", false)] {
            _ = try? await Task { try await chat.reply(to: text, say: { _ in withUnsafeCurrentTask { $0?.cancel() } }, act: { _, _, _ in "stopped" }) }.value
            chat.forgetUndone()
            XCTAssertEqual(chat.requests, ["how are you", "open font book"] + (stays ? [text] : ["tell me about rome"]), text)
        }
        chat.forgetLastTurn()
        chat.forgetLastTurn()
        XCTAssertEqual(chat.requests, ["how are you"])
        chat.forgetAll()
        XCTAssertEqual(chat.requests, [])
        _ = try await chat.reply(to: "how are you", say: { _ in }, act: { _, _, _ in "" })
        XCTAssertEqual(chat.requests, ["how are you"])
    }

    func testAQuestionOnTheScreenIsLeftAlone() {
        var key = TalkKey()
        for talk in [TalkKey.Talk.on, .answering, .off] {
            XCTAssertEqual(key.down(at: 0, talk, question: .other), .nothing)
            XCTAssertEqual(key.up(at: 2, talk), .nothing)
        }
        // The question came during the long press. The microphone still goes off.
        XCTAssertEqual(key.down(at: 3, .off), .start)
        XCTAssertEqual(key.up(at: 6, .on), .finish)
    }

    func testAPressOverAnOwnQuestionHearsOnlyTheAnswer() {
        var key = TalkKey()
        XCTAssertEqual(key.down(at: 0, .answering, question: .mine), .hearAnswer)
        XCTAssertEqual(key.up(at: 0.1, .answering), .endAnswer, "also after a short press, or the microphone would stay on")
        XCTAssertEqual(key.down(at: 1, .answering, question: .mine), .hearAnswer)
        XCTAssertEqual(key.up(at: 2, .off), .nothing, "the answer ended the talk while the key was down")
        // The microphone is on already.
        XCTAssertEqual(key.down(at: 3, .on, question: .mine), .nothing)
        XCTAssertEqual(key.up(at: 4, .on), .nothing)
        XCTAssertEqual(key.down(at: 5, .answering), .again, "without a question, it is a new talk as before")
    }

    /// Renders to memory. The microphone gives a tone.
    func testTheMicrophoneIsOnAgainOnlyWhileTheKeyIsDown() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        sound.frameLength = 4096
        for i in 0..<4096 { sound.floatChannelData![0][i] = sin(Float(i) / 10) / 2 }
        let audio = LiveAudio(makeEngine: {
            let engine = AVAudioEngine()
            try! engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            XCTAssertTrue(engine.inputNode.setManualRenderingInputPCMFormat(format) { _ in sound.audioBufferList })
            // The engine takes the microphone only if something uses it.
            engine.connect(engine.inputNode, to: engine.mainMixerNode, format: format)
            return engine
        })
        func render() throws {
            let out = AVAudioPCMBuffer(pcmFormat: audio.engine.manualRenderingFormat, frameCapacity: 4096)!
            for _ in 0..<20 { _ = try audio.engine.renderOffline(4096, to: out); usleep(2_000) }
        }
        let lock = NSLock()
        var first = 0, second = 0
        try audio.start { _ in lock.withLock { first += 1 } }
        try render()
        XCTAssertGreaterThan(lock.withLock { first }, 0)
        audio.stopHearing()
        usleep(300_000)
        // The key went up before macOS had started anything.
        audio.expectAnswer()
        audio.endAnswer()
        XCTAssertFalse(try audio.hearAnswer { _ in lock.withLock { second += 1 } })
        usleep(200_000)
        audio.expectAnswer()
        XCTAssertTrue(try audio.hearAnswer { _ in lock.withLock { second += 1 } })
        try render()
        let heard = lock.withLock { second }
        XCTAssertGreaterThan(heard, 0)
        audio.endAnswer()
        try? render()
        usleep(300_000)
        try render()
        XCTAssertLessThanOrEqual(lock.withLock { second }, heard + 1, "nothing counts after the key is up")
        // The voice still plays, on an engine without a microphone.
        audio.play([Float](repeating: 0.1, count: 24_000))
        usleep(100_000)
        XCTAssertTrue(audio.engine.isRunning)
        audio.stop()
    }

    /// A program with the name of the question window, but without a window. Not the real name, because a real question can be open now.
    func testAQuestionOfAnAssistantIsSeenToo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "blood-drive-questiox", program = folder.appendingPathComponent(name), run = Process()
        XCTAssertEqual(name.count, QuestionWindow.program.count)
        // macOS ends a copy of its own programs, so this makes one.
        let source = folder.appendingPathComponent("wait.c"), make = Process()
        try "#include <unistd.h>\nint main() { sleep(30); }".write(to: source, atomically: true, encoding: .utf8)
        make.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        make.arguments = [source.path, "-o", program.path]
        try make.run()
        make.waitUntilExit()
        XCTAssertFalse(QuestionWindow.isRunning(name))
        run.executableURL = program
        try run.run()
        usleep(200_000)
        XCTAssertTrue(QuestionWindow.isRunning(name))
        // Each press of the key waits for it.
        let took = (0..<5).map { _ in let began = now(); _ = QuestionWindow.isRunning("no such program"); return now() - began }.min()!
        XCTAssertLessThan(took, 0.05)
        run.terminate()
        run.waitUntilExit()
        XCTAssertFalse(QuestionWindow.isRunning(name))
    }

    func testTheSettingIsReadAndUnknownValuesMeanTheDefault() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(Settings().talkKey?.symbols, "⌃⌥B")
        for (value, key) in [("\"off\"", nil), ("\"f5\"", "f5"), ("\"b\"", "control+option+b"), ("7", "control+option+b"), ("[1]", "control+option+b")] {
            try #"{"talk_shortcut":\#(value)}"#.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(Settings.load(from: file).talkKey?.text, key, value)
        }
        try Settings.save("talk-shortcut", "off", to: file)
        XCTAssertNil(Settings.load(from: file).talkShortcut)
        XCTAssertThrowsError(try Settings.save("talk-shortcut", "b", to: file))
        XCTAssertEqual(Settings.names.last, "talk-shortcut")
        XCTAssertEqual(Settings().list.map(\.0), Settings.names)
        var same = Settings()
        try same.set("stop-shortcut", "control+option+b")
        XCTAssertNil(same.talkKey, "the shortcut that stops everything wins")
        same = Settings()
        same.mode = .text
        XCTAssertNil(same.talkKey)
    }

    func testKeysThatAreInUseAreRefusedWithAReason() throws {
        let settings = Settings(), macOS = [(code: 20, modifiers: 768), (code: 103, modifiers: 0x20000), (code: 3, modifiers: 0x20000 + 256)]
        func problem(_ keys: String, _ name: String = "talk-shortcut") throws -> String? { try XCTUnwrap(Shortcut(keys)).problem(for: name, settings, macOS: macOS) }
        XCTAssertNil(try problem("control+option+b"))
        XCTAssertNil(try problem("command+f"), "macOS has it only together with fn")
        XCTAssertEqual(try problem("control+option+escape"), "⌃⌥Esc already stops everything.")
        for picker in ["talk-shortcut", "stop-shortcut"] { XCTAssertEqual(try problem("control+option+a", picker), "Blood Drive needs ⌃⌥A for its questions.") }
        XCTAssertNil(try problem("control+option+return"))
        XCTAssertEqual(try problem("shift+command+3"), "macOS uses ⇧⌘3 for something else.")
        XCTAssertEqual(try problem("f11"), "macOS uses F11 for something else.")
        XCTAssertEqual(try problem("control+option+b", "stop-shortcut"), "⌃⌥B already starts a talk.")
        XCTAssertNil(try problem("control+option+escape", "stop-shortcut"))
        // The real list of this Mac.
        XCTAssertFalse(Shortcut.ofMacOS().isEmpty)
        XCTAssertNil(Settings.standardTalk.problem(for: "talk-shortcut", settings))
    }

    @MainActor func testTwoKeysCanBeTakenAndAnotherAppIsNoticed() throws {
        let one = HotKey(), stop = try XCTUnwrap(Shortcut("control+option+shift+command+f12")), talk = try XCTUnwrap(Shortcut("control+option+shift+command+f10"))
        for _ in 0..<2 {
            try one.register(stop)
            try one.register(talk, as: .talk)
            XCTAssertThrowsError(try HotKey().register(talk, as: .talk)) { XCTAssertTrue("\($0)".contains("⌃⌥⇧⌘F10 is used by another app"), "\($0)") }
            one.unregister()
            one.unregister(.talk)
        }
        let store = try XCTUnwrap(UserDefaults(suiteName: "blood-drive-test-\(UUID().uuidString)"))
        TalkKeyTaken.save(talk, in: store)
        XCTAssertTrue(TalkKeyTaken.isTaken(talk, in: store) && !TalkKeyTaken.isTaken(stop, in: store) && !TalkKeyTaken.isTaken(nil, in: store))
        TalkKeyTaken.save(nil, in: store)
        XCTAssertFalse(TalkKeyTaken.isTaken(talk, in: store))
    }

    func testTheMenuNamesTheKeyAndSaysWhenItOnlyAnswers() {
        let settings = Settings()
        XCTAssertEqual(VoiceApp.words(.off, settings, key: settings.talkKey).button, "Start Talking  ⌃⌥B")
        XCTAssertEqual(VoiceApp.words(.off, settings, hint: "Hold the key until the heartbeat.").note, "Microphone is off. Hold the key until the heartbeat.")
        let answering = VoiceApp.words(.answering, settings)
        XCTAssertEqual(answering.note, "Not listening, it answers")
        XCTAssertTrue(answering.canPress && answering.button.contains("⌃⌥Esc"))
        XCTAssertFalse(VoiceApp.mayCheck(.answering, settings))
    }

    /// Draws the page without showing it. With BLOOD_VOICE_PICTURES=FOLDER it also saves the pictures.
    @MainActor func testTheTalkPageShowsTheKey() async throws {
        _ = NSApplication.shared
        var heights: [CGFloat] = []
        for (name, value) in [("on", "control+option+b"), ("off", "off"), ("same", "control+option+escape")] {
            let model = SettingsModel()
            try model.settings.set("talk-shortcut", value)
            let window = SettingsWindow.make(model)
            // The window reads the file when it opens, and that would replace this.
            try await Task.sleep(for: .milliseconds(400))
            try model.settings.set("talk-shortcut", value)
            try await Task.sleep(for: .milliseconds(200))
            let view = try XCTUnwrap(window.contentView)
            view.layoutSubtreeIfNeeded()
            heights.append(view.fittingSize.height)
            if let folder = ProcessInfo.processInfo.environment["BLOOD_VOICE_PICTURES"] {
                let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: picture)
                try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/talk-key-\(name).png"))
            }
        }
        XCTAssertGreaterThan(heights[0], heights[1], "the keys are only there when it is on")
        XCTAssertGreaterThan(heights[2], heights[0], "the reason is there")
    }

    /// Renders to memory, so it uses no speaker.
    func testTheSpeakerMovesToAnEngineWithoutAMicrophone() throws {
        func offline() -> AVAudioEngine {
            let engine = AVAudioEngine()
            try! engine.enableManualRenderingMode(.offline, format: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, maximumFrameCount: 4096)
            return engine
        }
        for speed in [1, 1.2] {
            let audio = LiveAudio(speed: speed, makeEngine: offline)
            try audio.startSpeaker()
            let old = audio.engine
            audio.play([Float](repeating: 0.1, count: 2400))
            audio.letGoOfMicrophone()
            usleep(300_000)
            XCTAssertTrue(audio.engine === old, "a word that plays is not cut")
            audio.flush()
            usleep(300_000)
            XCTAssertFalse(audio.engine === old)
            XCTAssertFalse(old.isRunning)
            XCTAssertTrue(audio.engine.isRunning)
            // The answer that comes after it is really there.
            audio.play([Float](repeating: 0.1, count: 24_000))
            usleep(100_000)
            let out = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.engine.manualRenderingFormat, frameCapacity: 4096))
            var loudest: Float = 0
            for _ in 0..<8 {
                _ = try audio.engine.renderOffline(4096, to: out)
                loudest = max(loudest, (0..<Int(out.frameLength)).map { abs(out.floatChannelData![0][$0]) }.max() ?? 0)
            }
            XCTAssertGreaterThan(loudest, 0.05)
            audio.stop()
            XCTAssertFalse(audio.engine.isRunning)
        }
    }

    /// Computer speech in a file. Nothing is played.
    private func speech(_ text: String) throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav"), say = Process()
        defer { try? FileManager.default.removeItem(at: file) }
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", file.path, "--data-format=LEF32@22050", text]
        try say.run()
        say.waitUntilExit()
        return try AudioFileLoader.load(url: file, targetSampleRate: micRate)
    }

    /// Needs the speech models, but neither Ollama nor the graphics chip.
    func testALongPressAnswersAndThenEnds() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_HEAR"] == "ear", "Needs BLOOD_VOICE_HEAR=ear")
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self); ScriptedModel.always = nil }
        ScriptedModel.always = #"{"message":{"content":"[skip]"}}"#
        let speaker = SilentSpeaker(echoAfter: nil), control = NotedControl()
        speaker.start()
        let late = try speech("Open Chess.")
        var before: LocalEngine?
        /// One long press: says the text and lets go at its last sound.
        func press(_ text: String?, cuts: Bool = false, fresh: Bool = false) async throws -> (did: [String], took: Double, answered: Double?) {
            let engine = LocalEngine(Settings(), speaker: speaker, control: control, after: before)
            if fresh { engine.startFresh() }
            try await engine.start()
            while engine.isLoading { try await Task.sleep(for: .milliseconds(10)) }
            let mic = FakeMic(engine, speaker)
            mic.start()
            if let text {
                let sound = try speech(text), last = sound.lastIndex { abs($0) > 0.01 } ?? 0
                _ = await mic.say([Float](repeating: 0, count: micRate / 4) + sound[...last])
            }
            mic.stop()
            let up = now()
            engine.finishHearing()
            // What comes after the key is up is never heard.
            engine.hear(late)
            if cuts {
                while speaker.firstLoud(after: up) == nil, now() - up < 10 { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertTrue(speaker.playing(within: 0), "it still speaks")
            } else { await untilDone(engine, speaker) }
            let took = now() - up
            await engine.close()
            before = engine
            return (control.take(), took, speaker.firstLoud(after: up).map { $0 - up })
        }
        let silent = try await press(nil)
        XCTAssertEqual(silent.did, [])
        XCTAssertEqual(silent.took, 1, accuracy: 0.3)
        let open = try await press("Open Calculator.")
        XCTAssertEqual(open.did, ["open Calculator"])
        XCTAssertLessThan(try XCTUnwrap(open.answered), 1)
        XCTAssertGreaterThan(open.took, try XCTUnwrap(open.answered) + 1)
        print("LONG PRESS: the answer began \(open.answered ?? -1) s after the key went up, and the talk ended after \(open.took) s")
        // A question of the last talk is answered in the next one.
        ScriptedModel.always = #"{"message":{"content":"","tool_calls":[{"function":{"name":"close_app","arguments":{"app":"Calculator"}}}]}}"#
        let asks = try await press("Stop Calculator.")
        XCTAssertEqual(asks.did, [])
        let yes = try await press("Yes, please.")
        XCTAssertEqual(yes.did, ["close Calculator"])
        // A long press over the question goes on with it. A short one does not.
        for fresh in [false, true] {
            let cut = try await press("Stop Calculator.", cuts: true)
            XCTAssertEqual(cut.did, [])
            let yes = try await press("Yes, please.", fresh: fresh)
            XCTAssertEqual(yes.did, fresh ? [] : ["close Calculator"])
            ScriptedModel.always = #"{"message":{"content":"","tool_calls":[{"function":{"name":"close_app","arguments":{"app":"Calculator"}}}]}}"#
        }
        // An open question on the screen keeps the talk.
        control.isAsking = true
        let engine = LocalEngine(Settings(), speaker: speaker, control: control)
        Task { try? await Task.sleep(for: .seconds(2)); control.isAsking = false }
        let began = now()
        await untilDone(engine, speaker)
        XCTAssertEqual(now() - began, 3, accuracy: 0.4)
    }
}
