import AudioCommon
import Foundation
import XCTest
@testable import BloodVoice

/// Spoken requests from sound files, through the same way as in a talk. Nothing is played, and no app is touched.
/// BLOOD_VOICE_HEAR=text only writes what speech to text makes of them. BLOOD_VOICE_HEAR=talk needs Ollama and the
/// graphics chip too. BLOOD_VOICE_HEAR=ear goes the whole way of the sound, but needs no graphics chip: it shows what the
/// rules make of the text, and where the model would decide. BLOOD_VOICE_ONLY=close,quit takes only sentences with one of
/// these words. BLOOD_VOICE_SOUNDS=FOLDER keeps the sound files, so that two versions can hear the same ones.
final class HearingTests: XCTestCase {
    private static let apps = ["Comfy Desktop", "Xcode", "Google Chrome", "TextEdit", "DaVinci Resolve"]
    /// The sentence, and what must happen.
    private static let sentences: [(String, String)] = apps.flatMap { app in [
        ("Close \(app).", "close \(app)"), ("Could you please close \(app) for me?", "close \(app)"), ("Go ahead and close the \(app) app now.", "close \(app)"),
        ("Open \(app).", "open \(app)"), ("Can you open up \(app), please?", "open \(app)"),
        ("Quit \(app).", "close \(app)"), ("I want you to quit \(app).", "close \(app)"),
    ] } + [
        ("Use the calculator to enter 5400 times 20 percent.", "press 5 4 0 0 Multiply 2 0 Percent Equals"),
        ("Mike, turn off the calculator and do it in your head.", ""), ("Anna, could you close the door please?", ""), ("Dad, open the window, it is hot in here.", ""),
        ("Did you close the garage last night?", ""), ("The store closed at nine, so we went home.", ""), ("Honey, where did you put my clothes?", ""),
        ("Lucy, open your book on page ten.", ""), ("We closed the deal with the comfy chair people.", ""), ("Steve, can you quit smoking for me?", ""),
        ("I told him to close his account at the bank.", ""), ("Open wide, said the dentist.", ""), ("Kids, close your eyes and count to twenty.", ""),
    ]

    /// Not used while the rules were written. "" is right if nothing starts, also if Blood Drive asks. BLOOD_VOICE_SET=new takes these.
    private static let fresh: [(String, String)] = [
        ("Stop Xcode.", ""), ("Quit Comfy.", "close Comfy Desktop"), ("Open Comfy UI.", "open Comfy Desktop"), ("Open Comfy.", "open Comfy Desktop"), ("Close Comfy UI, please.", "close Comfy Desktop"),
        ("Close Chrome.", ""), ("Shut down TextEdit, please.", "close TextEdit"), ("Exit out of DaVinci Resolve.", "close DaVinci Resolve"), ("Quit Calculator.", "close Calculator"),
        ("Would you close Safari for me, please?", "close Safari"), ("Please open Obsidian.", "open Obsidian"), ("Can you quit Android Studio?", "close Android Studio"), ("Open the Music app.", "open Music"),
        ("Close Mail now.", "close Mail"), ("End Comfy Desktop.", ""),
        ("Close the Safari window.", "task"), ("Close Xcode, never mind.", ""), ("Is Mail open?", ""), ("Mike, quit Chrome for me.", ""), ("Close the book and listen to me.", ""), ("Open the window, it is hot in here.", ""),
        ("Sarah, could you quit humming?", ""), ("The music was open to everybody.", ""), ("They will close the comfy cafe on Sunday.", ""), ("My clothes are still at the cleaners.", ""), ("He quit his job at the studio.", ""),
        ("Tom, shut the door behind you.", ""), ("I never open mail on the weekend.", ""),
    ]

    /// Written on December 30, 2026, before the changes to the hearing, and run only after them. "task" is a request for the model.
    private static let third: [(String, String)] = [
        ("Quit Safari.", "close Safari"), ("Close Notes, please.", "close Notes"), ("Open Calendar.", "open Calendar"), ("Could you open Reminders?", "open Reminders"), ("Quit Docker.", "close Docker"),
        ("Please quit Blender.", "close Blender"), ("Close Discord for me.", "close Discord"), ("Open the Terminal app.", "open Terminal"), ("Can you close Preview?", "close Preview"), ("Exit Photos.", "close Photos"),
        ("Quit Messages.", "close Messages"), ("I need to open Logic Pro.", "open Logic Pro"), ("Quit Obsidian now.", "close Obsidian"), ("Open Font Book.", "open Font Book"), ("Shut down Discord.", "close Discord"),
        ("Hey, open Maps.", "open Maps"), ("Just close Weather.", "close Weather"), ("Open up GarageBand, please.", "open GarageBand"), ("Quit the Music app.", "close Music"), ("Would you quit Blender for me?", "close Blender"),
        ("Close Visual Studio Code.", "close Visual Studio Code"), ("Open Activity Monitor.", "open Activity Monitor"), ("Quit Microsoft Word.", "close Microsoft Word"), ("Open System Settings.", "open System Settings"), ("Close Microsoft Teams, thanks.", "close Microsoft Teams"),
        ("Quit Stickies.", "close Stickies"), ("Open Stocks.", "open Stocks"), ("Close Telegram.", "close Telegram"), ("Could you please quit Contacts?", "close Contacts"), ("Open WhatsApp.", "open WhatsApp"),
        ("Write a note that says buy milk.", "task"), ("Turn the volume down.", "task"), ("Make a new folder on the desktop.", "task"), ("Set a timer for ten minutes.", "task"), ("Search my mail for the invoice.", "task"),
        ("Play the next song.", "task"), ("Send a message to Laura that I am late.", "task"), ("Add eggs to my shopping list.", "task"), ("Press seven plus eight in Calculator.", "task"), ("Create an event for Friday at noon.", "task"),
        ("Tom, open the garage, please.", ""), ("Jen, close your laptop and come here.", ""), ("Max, quit it.", ""), ("Bob, could you turn down the music?", ""), ("Kate, write that down for me.", ""),
        ("Sam, open the mail when you get home.", ""), ("Ben, send me the photos tonight.", ""), ("Liz, close the window, please.", ""), ("Joe, set the table.", ""), ("Pam, play that song again.", ""),
        ("Mum, can you open this jar?", ""), ("Ann, stop the car.", ""), ("Jack, find your shoes.", ""), ("Meg, delete my number.", ""), ("Nick, start the engine.", ""), ("Rex, drop it.", ""),
        ("Welcome back to the channel, today we open a new pack of cards.", ""), ("Click the link below and turn on notifications.", ""), ("The company will close three stores this year.", ""), ("He quit after nine seasons with the team.", ""),
        ("Preheat the oven and set a timer for twenty minutes.", ""), ("Good notes help you study.", ""), ("Could mail be any slower?", ""), ("Quick question for you, Ann.", ""), ("Good music, I like this one.", ""), ("Could messages wait until dinner?", ""),
        ("I closed the safari park gate.", ""), ("She opened a photo studio in town.", ""), ("Did you write to your sister?", ""), ("The weather was great on the trip.", ""), ("We should start dinner soon.", ""), ("I will call you when I get to the station.", ""),
        ("Sit down, please, and be quiet.", ""), ("He told her to close the door and never open it again.", ""), ("Up next, the news at six.", ""), ("Tim, shut the fridge.", ""), ("Your clothes are in the dryer.", ""), ("Ed, open up, it's me.", ""),
        ("Roll the dough and close the edges with a fork.", ""), ("Dan, move your bike.", ""),
    ]

    /// Written after the rules for "quit" and before their only run: requests to close, and talk with the same words. BLOOD_VOICE_SET=fourth takes these.
    private static let fourth: [(String, String)] = [
        ("Quit Safari.", "close Safari"), ("Quit Xcode.", "close Xcode"), ("Quit Calculator.", "close Calculator"), ("Quit TextEdit.", "close TextEdit"), ("Quit Discord.", "close Discord"), ("Quit Telegram.", "close Telegram"),
        ("Quit Obsidian.", "close Obsidian"), ("Quit Docker.", "close Docker"), ("Quit Google Chrome.", "close Google Chrome"), ("Quit DaVinci Resolve.", "close DaVinci Resolve"), ("Quit Comfy Desktop.", "close Comfy Desktop"), ("Quit Logic Pro.", "close Logic Pro"),
        ("Quit Font Book.", "close Font Book"), ("Quit Activity Monitor.", "close Activity Monitor"), ("Quit Image Capture.", "close Image Capture"), ("Quit Keynote.", "close Keynote"), ("Quit Stickies.", "close Stickies"), ("Quit Tailscale.", "close Tailscale"),
        ("Quit WhatsApp.", "close WhatsApp"), ("Quit Terminal.", "close Terminal"), ("Quit Android Studio.", "close Android Studio"), ("Quit Microsoft Excel.", "close Microsoft Excel"), ("Quit GarageBand.", "close GarageBand"), ("Close Safari.", "close Safari"),
        ("Close Telegram.", "close Telegram"), ("Close Keynote.", "close Keynote"), ("Close Font Book.", "close Font Book"), ("Close Docker.", "close Docker"), ("Close Activity Monitor.", "close Activity Monitor"), ("Close Terminal.", "close Terminal"),
        ("With Tom.", ""), ("Good music.", ""), ("Quick question.", ""), ("Queen of hearts.", ""), ("With pleasure.", ""),
        ("Good morning, Anna.", ""), ("Good news, everybody.", ""), ("Quick, close the door!", ""), ("With milk and sugar, please.", ""), ("Would you look at that.", ""),
        ("Could be worse.", ""), ("Good job, Sam.", ""), ("Quick notes from the meeting.", ""), ("Good photos, Ben.", ""), ("With music it is more fun.", ""),
        ("Would mail be faster?", ""), ("Queen or king?", ""), ("Grid or list?", ""), ("Quite good, thank you.", ""), ("Good home, good life.", ""),
        ("A quick preview of the show.", ""), ("With Safari it works.", ""), ("Good calculator, that one.", ""), ("A terminal illness is hard on a family.", ""), ("We went on a safari with Tom.", ""),
        ("The discord between them is old.", ""), ("Good keynote this morning, right?", ""), ("With a calculator, please.", ""), ("I quit coffee in May.", ""), ("Good chess players think ahead.", ""),
        ("Wood or metal?", ""), ("Kit, come here.", ""), ("Would Terminal two be closer?", ""), ("Quick, call Laura!", ""), ("Good weather today.", ""),
        ("With messages like that, who needs friends?", ""), ("The docker went home after his shift.", ""), ("Quilts are warm.", ""), ("Quid pro quo.", ""), ("With discord comes trouble.", ""),
    ]

    private struct Sample { let sentence: String, right: String, voice: String, sound: [Float] }

    private func samples(_ voices: [(name: String, speed: Double)]) async throws -> [Sample] {
        let only = ProcessInfo.processInfo.environment["BLOOD_VOICE_ONLY"]?.lowercased().split(separator: ",").map(String.init)
        let sets = ["new": Self.fresh, "third": Self.third, "fourth": Self.fourth], set = ProcessInfo.processInfo.environment["BLOOD_VOICE_SET"] ?? "old"
        let wanted = (sets[set] ?? Self.sentences).filter { sentence in only?.contains { sentence.0.lowercased().contains($0) } ?? true }
        let kept = ProcessInfo.processInfo.environment["BLOOD_VOICE_SOUNDS"].map { URL(fileURLWithPath: $0) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var all: [Sample] = []
        for voice in voices {
            // The app's own voices have names such as am_michael.
            let own = voice.name.contains("_") || voice.name == "alba" ? try await LocalVoice.load(voice.name, speed: voice.speed) : nil
            for (sentence, right) in wanted {
                var sound: [Float] = []
                let copy = kept?.appendingPathComponent("\(voice.name) \(voice.speed) \(sentence.filter { $0.isLetter || $0.isNumber || $0 == " " }).wav")
                if let copy, FileManager.default.fileExists(atPath: copy.path) {
                    sound = try AudioFileLoader.load(url: copy, targetSampleRate: micRate)
                } else if let own {
                    try await own.speak(sentence) { sound += $0; return true }
                    sound = (0..<sound.count * 2 / 3).map { i in let at = i * 3 / 2; return i % 2 == 0 || at + 1 >= sound.count ? sound[at] : (sound[at] + sound[at + 1]) / 2 }
                } else {
                    let file = folder.appendingPathComponent("one.wav"), say = Process()
                    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    say.arguments = ["-v", voice.name, "-r", "\(Int(voice.speed))", "-o", file.path, "--data-format=LEF32@22050", sentence]
                    try say.run()
                    say.waitUntilExit()
                    sound = try AudioFileLoader.load(url: file, targetSampleRate: micRate)
                }
                if let copy, !FileManager.default.fileExists(atPath: copy.path) { try WAVWriter.write(samples: sound, sampleRate: micRate, to: copy) }
                XCTAssertGreaterThan(sound.count, micRate / 2, "\(voice.name) made no sound")
                all.append(Sample(sentence: sentence, right: right, voice: "\(voice.name) \(voice.speed)", sound: sound))
            }
        }
        return all
    }

    func testWhatSpeechToTextWrites() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_HEAR"] == "text", "Needs BLOOD_VOICE_HEAR=text")
        let (speech, _) = try await LocalModels.shared.load(Settings())
        let quiet = [Float](repeating: 0, count: micRate / 2)
        for one in try await samples([("Daniel", 180), ("Eddy (English (US))", 170), ("Flo (English (US))", 220), ("Kathy", 190), ("am_michael", 1), ("af_heart", 1.2), ("alba", 1)]) {
            // Without it, the buffers of the Neural Engine stay until the test ends, and after some hundred sentences there is no room for more.
            try autoreleasepool {
                let session = try speech.recognizer.newSession()
                let parts = try session.pushAudio(quiet + one.sound + quiet) + session.finalize()
                print("HEARD | \(one.voice) | \(one.sentence) | \(withoutFiller(parts.filter(\.isFinal).map(\.text).joined(separator: " ")))")
            }
        }
    }

    /// Two seconds of silence after a sentence, as the library is and as this app uses it.
    func testNoTextIsLostInSilence() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["BLOOD_VOICE_HEAR"] == "ear", "Needs BLOOD_VOICE_HEAR=ear")
        let (speech, _) = try await LocalModels.shared.load(Settings())
        let quiet = [Float](repeating: 0, count: micRate / 2)
        let all = try await samples([(environment["BLOOD_VOICE_BY"] ?? "Daniel", environment["BLOOD_VOICE_BY"]?.contains("_") == true ? 1 : 180)])
        var lost = [0, 0]
        for one in all {
            for (i, make) in [speech.recognizer.createSession, speech.recognizer.newSession].enumerated() {
                try autoreleasepool {
                    let session = try make()
                    let parts = try session.pushAudio(quiet + one.sound + quiet + quiet + quiet + quiet) + session.finalize()
                    if !parts.contains(where: { $0.isFinal && !$0.text.isEmpty }) { lost[i] += 1 }
                }
            }
        }
        print("LOST | \(all[0].voice) | \(all.count) sentences | as the library is: \(lost[0]) | as this app uses it: \(lost[1])")
        XCTAssertEqual(lost[1], 0)
    }

    /// Two sentences in one talk: nothing of the first one may be in the second.
    func testNoTextGoesIntoTheNextSentence() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_HEAR"] == "ear", "Needs BLOOD_VOICE_HEAR=ear")
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self); ScriptedModel.always = nil }
        ScriptedModel.always = #"{"message":{"content":"[skip]"}}"#
        let all = try await samples([("Samantha", 180)]).filter { ["The store closed at nine, so we went home.", "Open wide, said the dentist.", "Did you close the garage last night?"].contains($0.sentence) }
        for gap in [0.7, 2, 4] {
            let heard = try await Self.hears(all.reduce(into: []) { $0 += $1.sound + [Float](repeating: 0, count: Int(gap * Double(micRate))) })
            let marks = [Set(["garage"]), ["store"], ["dentist"]]
            XCTAssertEqual(heard.map { Set($0.split(separator: " ").map(String.init)).intersection(["garage", "store", "dentist"]) }, marks, "\(gap) s: \(heard)")
        }
    }

    /// A short first word and the pause after it are not lost, but the sound of an answer never comes back.
    func testTheStretchBeforeIsKeptForAMoment() {
        func second(_ value: Float, _ long: Double = 1) -> [Float] { [Float](repeating: value, count: Int(long * Double(micRate))) }
        func longer(word: Double = 0.4, pause: Double, playing: Double? = nil) -> [Float]? {
            var one = Stretches()
            one.add(second(0, 3))
            _ = one.start { _ in false }
            one.add(second(1, word))
            one.end()
            one.add(second(0, pause))
            return one.start { within in playing.map { $0 < within } ?? false }.longer
        }
        XCTAssertEqual(longer(pause: 0.4)?.filter { $0 == 1 }.count, second(1, 0.4).count)
        XCTAssertEqual(longer(pause: 0.4)?.count, second(0, 0.5 + 0.4 + 0.4).count)
        XCTAssertEqual(longer(word: 5, pause: 1)?.count, second(0, 2).count, "At most the last second of it")
        XCTAssertNil(longer(pause: 1.6))
        XCTAssertNil(longer(pause: 0.4, playing: 1.2), "The speaker was on")
        XCTAssertNotNil(longer(pause: 0.4, playing: 1.4))
        var first = Stretches()
        first.add(second(1))
        let start = first.start { _ in false }
        XCTAssertEqual(start.sound.count, micRate / 2)
        XCTAssertNil(start.longer, "Nothing was before it")
    }

    func testTheLongerTextOnlyAddsWordsInFront() {
        for (text, longer, right) in [
            ("comfy desktop", "quit comfy desktop", "quit comfy desktop"), ("x code", "quit xcode", "quit xcode"), ("", "close mail", "close mail"), ("open mail", nil, "open mail"),
            ("open the music app", "huh open the music lab", "open the music app"), ("quit comfy", "", "quit comfy"), ("shut down text edit", "shutdown text edit", "shut down text edit"), ("quit comfy", "quitcomfi", "quit comfy"),
        ] as [(String, String?, String)] { XCTAssertEqual(Stretches.best(text, longer: longer), right) }
    }

    /// The texts of one talk with this sound, four times as fast as in a real one.
    private static func hears(_ sound: [Float]) async throws -> [String] {
        let engine = LocalEngine(Settings(), speaker: SilentSpeaker(echoAfter: nil), control: NotedControl()), lock = NSLock()
        var heard: [String] = []
        engine.onHeard = { text in lock.withLock { heard.append(text) } }
        try await engine.start()
        let all = [Float](repeating: 0, count: micRate) + sound + [Float](repeating: 0, count: micRate * 3 / 2)
        for from in stride(from: 0, to: all.count, by: micRate / 50) {
            engine.hear(Array(all[from..<min(from + micRate / 50, all.count)]))
            try await Task.sleep(for: .milliseconds(5))
        }
        // On a busy Mac, the sound can wait in line for a while.
        var quiet = now()
        while now() - quiet < 0.4 {
            if engine.isBusy { quiet = now() }
            try await Task.sleep(for: .milliseconds(10))
        }
        await engine.close()
        return lock.withLock { heard }
    }

    /// BLOOD_VOICE_BY=Karen,Moira takes these voices.
    private static func voices(_ usual: String) -> [(String, Double)] {
        let speeds = ["am_michael": 1.0, "af_heart": 1.2, "alba": 1, "Flo (English (US))": 200]
        return (ProcessInfo.processInfo.environment["BLOOD_VOICE_BY"] ?? usual).split(separator: ",").map { (String($0), speeds[String($0)] ?? 180) }
    }

    /// What the rules do with a text before any model: an action, a question, "model" if only the model can tell, or nothing.
    private static func decided(_ text: String) -> String {
        let installed = Apps.installed(), running = { Set(installed) }
        if tookItBack(text) { return "" }
        if let direct = directRequest(text, installed: { installed }) { return "\(direct.tool == "open_app" ? "open" : "close") \(direct.app)" }
        if let unsure = unsureRequest(text, installed: { installed }, running: running) { return "asks \(unsure.app)" }
        if let unclear = unclearRequest(text, installed: { installed }, running: running) { return "asks \(unclear.app)" }
        return asksForTask(text, installed: installed) || asksForSum(text) ? "model" : ""
    }

    /// The real way of the sound, four times as fast as in a talk. The model is a stand-in that takes nothing for itself.
    func testWhatATalkUnderstands() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["BLOOD_VOICE_HEAR"] == "ear", "Needs BLOOD_VOICE_HEAR=ear")
        URLProtocol.registerClass(ScriptedModel.self)
        defer { URLProtocol.unregisterClass(ScriptedModel.self); ScriptedModel.always = nil }
        ScriptedModel.always = #"{"message":{"content":"[skip]"}}"#
        // BLOOD_VOICE_FRONT=FILE is a sound before each sentence, such as a cough. BLOOD_VOICE_PAUSE is the silence between them.
        let pause = Double(environment["BLOOD_VOICE_PAUSE"] ?? "") ?? 0.6
        let front = try environment["BLOOD_VOICE_FRONT"].map { try AudioFileLoader.load(url: URL(fileURLWithPath: $0), targetSampleRate: micRate) + [Float](repeating: 0, count: Int(pause * Double(micRate))) } ?? []
        for one in try await samples(Self.voices("Daniel,Samantha,am_michael")) {
            let texts = try await Self.hears(front + one.sound)
            print("EAR | \(one.voice) | \(one.sentence) | \(one.right) | \(texts.joined(separator: " / ")) | \(texts.map(Self.decided).filter { !$0.isEmpty }.joined(separator: " / "))")
        }
    }

    func testSpokenRequestsDoTheRightThing() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["BLOOD_VOICE_HEAR"] == "talk", "Needs BLOOD_VOICE_HEAR=talk")
        let all = try await samples(Self.voices("Daniel,Flo (English (US)),am_michael,Samantha")), control = NotedControl(), speaker = SilentSpeaker(echoAfter: nil)
        speaker.start()
        var settings = Settings()
        settings.llm = environment["BLOOD_VOICE_MODEL"] ?? settings.llm
        var wrong = 0
        for one in all {
            // A new talk each time, so that one request can't help the next one.
            let engine = LocalEngine(settings, speaker: speaker, control: control)
            try await engine.start()
            while engine.isLoading { try await Task.sleep(for: .milliseconds(20)) }
            let mic = FakeMic(engine, speaker)
            mic.start()
            _ = control.take()
            log("TALK \(one.voice): \(one.sentence)")
            let end = await mic.say([Float](repeating: 0, count: micRate / 4) + one.sound).end
            // The pause, the answer, and time for a wrong second action.
            while now() < end + 2 || (now() < end + 20 && (engine.isBusy || speaker.playing(within: 0.5))) { try await Task.sleep(for: .milliseconds(20)) }
            mic.stop()
            await engine.close()
            let did = control.take().joined(separator: ", ")
            let isRight = did == one.right || (one.right == "task" && (did.isEmpty || did.hasPrefix("task")))
            if !isRight { wrong += 1 }
            log("RESULT \(isRight ? "right" : "WRONG") | \(one.voice) | \(one.sentence) | did: \(did)")
        }
        log("RESULT \(all.count - wrong) of \(all.count) right")
        XCTAssertEqual(wrong, 0)
    }
}

/// Notes what would happen, and answers like the real apps.
final class NotedControl: Control {
    private let lock = NSLock()
    private var did: [String] = []
    func take() -> [String] { lock.withLock { defer { did = [] }; return did } }
    private func note(_ what: String) { lock.withLock { did.append(what) } }
    func press(_ names: [String]) -> String { note("press " + names.joined(separator: " ")); return "pressed \(names.count) buttons. Calculator now shows 1080" }
    func open(_ app: String) -> String { note("open \(app)"); return "\(app) is open and in front" }
    func close(_ app: String) -> String { note("close \(app)"); return "\(app) is closed" }
    func task(_ request: String, say: (String) -> Void) -> TaskEnd { note("task \(request)"); return .failed("This is only a test.") }
    func stop() {}
    func stopAll() {}
    var isAsking = false
    var asks: (() -> Void)?
    var session: String?
}
