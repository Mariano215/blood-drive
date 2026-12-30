import AudioCommon
import Foundation
import XCTest
@testable import BloodVoice

/// Spoken requests from sound files, through the same way as in a talk. Nothing is played, and no app is touched.
/// BLOOD_VOICE_HEAR=text only writes what speech to text makes of them. BLOOD_VOICE_HEAR=talk needs Ollama and the
/// graphics chip too. BLOOD_VOICE_ONLY=close,quit takes only sentences with one of these words.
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

    private struct Sample { let sentence: String, right: String, voice: String, sound: [Float] }

    private func samples(_ voices: [(name: String, speed: Double)]) async throws -> [Sample] {
        let only = ProcessInfo.processInfo.environment["BLOOD_VOICE_ONLY"]?.lowercased().split(separator: ",").map(String.init)
        let wanted = (ProcessInfo.processInfo.environment["BLOOD_VOICE_SET"] == "new" ? Self.fresh : Self.sentences).filter { sentence in only?.contains { sentence.0.lowercased().contains($0) } ?? true }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var all: [Sample] = []
        for voice in voices {
            // The app's own voices have names such as am_michael.
            let own = voice.name.contains("_") || voice.name == "alba" ? try await LocalVoice.load(voice.name, speed: voice.speed) : nil
            for (sentence, right) in wanted {
                var sound: [Float] = []
                if let own {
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
            let session = try speech.recognizer.createSession()
            let parts = try session.pushAudio(quiet + one.sound + quiet) + session.finalize()
            print("HEARD | \(one.voice) | \(one.sentence) | \(withoutFiller(parts.filter(\.isFinal).map(\.text).joined(separator: " ")))")
        }
    }

    func testSpokenRequestsDoTheRightThing() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["BLOOD_VOICE_HEAR"] == "talk", "Needs BLOOD_VOICE_HEAR=talk")
        let voices = [("Daniel", 180.0), ("Flo (English (US))", 200), ("am_michael", 1), ("Samantha", 180)].filter { environment["BLOOD_VOICE_BY"].map($0.0.contains) ?? true }
        let all = try await samples(voices), control = NotedControl(), speaker = SilentSpeaker(echoAfter: nil)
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
            while now() < end + 2 || (now() < end + 12 && speaker.playing(within: 0.5)) { try await Task.sleep(for: .milliseconds(20)) }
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
private final class NotedControl: Control {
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
    let isAsking = false
    var asks: (() -> Void)?
    var session: String?
}
