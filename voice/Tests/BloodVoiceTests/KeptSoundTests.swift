import AVFoundation
import XCTest
@testable import BloodVoice

/// The sound setup that waits for the talk shortcut, with a stand-in for macOS. No microphone and no sound.
@MainActor final class KeptSoundTests: XCTestCase {
    private final class Setup: SoundSetup, @unchecked Sendable {
        let speed: Double, end: SetupEnd, takes: Double
        var isFresh = true, stops = 0
        init(_ speed: Double, _ end: SetupEnd, _ takes: Double) { (self.speed, self.end, self.takes) = (speed, end, takes) }
        func prepare() async -> SetupEnd { try? await Task.sleep(for: .seconds(takes)); return end }
        func stop() { stops += 1 }
    }
    private var made: [Setup] = [], end = SetupEnd.ready, takes = 0.0, microphone = false
    private lazy var kept = KeptSound<Setup>(pause: 0.05, menuTime: 0.2, microphoneRuns: { self.microphone }) {
        self.made.append(Setup($0, self.end, self.takes))
        return self.made.last!
    }
    private func wait(_ seconds: Double = 0.15) async { try? await Task.sleep(for: .seconds(seconds)) }
    private var open: Int { made.filter { $0.stops == 0 }.count }

    func testOneIsReadyWhileTheShortcutIsOn() async {
        kept.keep(1)
        await wait()
        kept.keep(1)
        await wait(0.3)
        XCTAssertEqual(made.count, 1, "it stays, and there is only one")
        let taken = await kept.take(1)
        XCTAssertTrue(taken === made[0])
        // Nothing during the talk, whatever happens.
        kept.devicesChanged(); kept.didWake(); kept.microphoneChanged(); kept.keep(1.2); kept.menuOpened(1.2)
        await wait()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made[0].stops, 0, "it belongs to the talk now")
        kept.talkEnded()
        await wait()
        XCTAssertEqual(made.map(\.speed), [1, 1.2])
    }

    func testRightAfterATalkItWaitsOnlyForTheDevices() async {
        let kept = KeptSound<Setup>(pause: 0.6, menuTime: 9, microphoneRuns: { self.microphone }) { self.made.append(Setup($0, .ready, 0)); return self.made.last! }
        kept.keep(1)
        await wait(0.8)
        XCTAssertEqual(made.count, 1)
        _ = await kept.take(1)
        kept.talkEnded()
        await wait()
        XCTAssertEqual(made.count, 2, "at once")
        // macOS can say a little later that the microphone is off.
        _ = await kept.take(1)
        microphone = true
        kept.talkEnded()
        await wait()
        XCTAssertEqual(made.count, 2)
        microphone = false
        kept.microphoneChanged()
        await wait()
        XCTAssertEqual(made.count, 3)
        // The devices changed at the end of the talk.
        _ = await kept.take(1)
        kept.devicesChanged()
        kept.talkEnded()
        await wait()
        XCTAssertEqual(made.count, 3)
        await wait(0.7)
        XCTAssertEqual(made.count, 4)
        // The speaker went back to its other rate after the talk, so that one is too old.
        _ = await kept.take(1)
        kept.talkEnded()
        await wait()
        XCTAssertEqual(made.count, 5)
        made[4].isFresh = false
        await wait(1.4)
        XCTAssertEqual(made.count, 6)
        XCTAssertEqual(made[4].stops, 1)
    }

    func testNoneWithoutTheShortcutOrThePermission() async {
        kept.keep(nil)
        kept.devicesChanged(); kept.didWake(); kept.talkEnded()
        await wait()
        XCTAssertEqual(made.count, 0)
        let none = await kept.take(1)
        XCTAssertNil(none, "the talk makes its own")
        kept.talkEnded()
        // Then the permission comes, and later the shortcut is turned off.
        kept.keep(1)
        await wait()
        XCTAssertEqual(open, 1)
        kept.keep(nil)
        await wait()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(open, 0)
        // The menu still makes one for a moment.
        kept.menuOpened(1)
        await wait(0.05)
        XCTAssertEqual(open, 1)
        await wait(0.3)
        XCTAssertEqual(open, 0)
    }

    func testANewOneAfterTheDevicesChangedAndAfterSleep() async {
        kept.keep(1)
        await wait()
        for _ in 0..<5 { kept.devicesChanged(); await wait(0.01) }
        XCTAssertEqual(made.count, 1, "it waits until nothing changes any more")
        await wait()
        XCTAssertEqual(made.count, 2)
        kept.willSleep()
        kept.devicesChanged(); kept.talkEnded()
        await wait()
        XCTAssertEqual(open, 0)
        XCTAssertEqual(made.count, 2)
        kept.didWake()
        await wait()
        XCTAssertEqual(open, 1)
        XCTAssertEqual(made.count, 3)
    }

    func testAnotherProgramUsesTheMicrophone() async {
        kept.keep(1)
        await wait()
        // Long after the setup.
        try? await Task.sleep(for: .seconds(2))
        microphone = true
        kept.microphoneChanged()
        await wait()
        XCTAssertEqual(open, 0)
        kept.devicesChanged(); kept.menuOpened(1)
        await wait()
        XCTAssertEqual(made.count, 1)
        microphone = false
        kept.microphoneChanged()
        await wait()
        XCTAssertEqual(open, 1)
    }

    func testASetupThatTurnsTheMicrophoneOnIsNotTriedAgain() async {
        for soonAfter in [false, true] {
            made = []
            end = soonAfter ? .ready : .microphoneRan
            kept.keep(1)
            kept.devicesChanged()
            await wait()
            if soonAfter { microphone = true; kept.microphoneChanged(); microphone = false; kept.microphoneChanged(); await wait() }
            kept.talkEnded(); kept.didWake(); kept.menuOpened(1)
            await wait()
            XCTAssertEqual(made.count, 1)
            XCTAssertEqual(open, 0)
            end = .ready
            kept.devicesChanged()
            await wait()
            XCTAssertEqual(made.count, 2)
        }
    }

    func testABadOneIsNotUsed() async {
        for bad in 0..<4 {
            made = []
            end = bad == 0 ? .failed : .ready
            takes = bad == 1 ? 0.2 : 0
            kept.keep(1)
            kept.devicesChanged()
            await wait(0.1)
            if bad == 2 { made[0].isFresh = false }
            let taken = await kept.take(bad == 3 ? 1.2 : 1)
            // The second is only slow, so the talk waits for it.
            XCTAssertEqual(taken != nil, bad == 1, "\(bad)")
            await wait(0.05)
            XCTAssertEqual(made.count, 1)
            XCTAssertEqual(made[0].stops, bad == 1 ? 0 : 1)
            kept.talkEnded()
        }
    }

    /// Renders to memory. The first engine is the kept one, and it does not start any more.
    func testAKeptSetupThatDoesNotStartIsReplaced() async throws {
        final class Broken: AVAudioEngine { override func start() throws { throw Problem("too old") } }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        for prepares in [true, false] {
            var count = 0
            let audio = LiveAudio(makeEngine: {
                count += 1
                let engine = count == 1 ? Broken() : AVAudioEngine()
                try! engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
                _ = engine.inputNode.setManualRenderingInputPCMFormat(format) { _ in nil }
                engine.connect(engine.inputNode, to: engine.mainMixerNode, format: format)
                return engine
            })
            if prepares { let end = await audio.prepare(); XCTAssertEqual(end, .ready) }
            let result = Result { try audio.start { _ in } }
            XCTAssertEqual(count, prepares ? 2 : 1)
            if prepares { XCTAssertNoThrow(try result.get()); XCTAssertTrue(audio.engine.isRunning) } else { XCTAssertThrowsError(try result.get()) }
            audio.stop()
        }
    }
}
