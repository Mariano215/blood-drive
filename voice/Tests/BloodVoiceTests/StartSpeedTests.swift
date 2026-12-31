import AVFoundation
import CoreAudio
import XCTest
@testable import BloodVoice

/// How fast the microphone starts, in three ways. This turns the real microphone on, so it needs BLOOD_VOICE_MIC=yes and a yes
/// from the person at the Mac. It plays nothing and keeps no sound: it prints only times, numbers and the names of devices.
final class StartSpeedTests: XCTestCase {
    private static let runs = 10

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLOOD_VOICE_MIC"] == "yes", "Needs BLOOD_VOICE_MIC=yes")
        // Without this check, macOS would open a question on the screen.
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        guard status == .authorized else { throw Problem("The app that runs this may not use the microphone (status \(status.rawValue)). Nothing was started.") }
        try XCTSkipIf(Device.input.runs, "Another app uses the microphone now")
        print("SPEED | microphone: \(Device.input.line) | speaker: \(Device.output.line)")
    }

    /// Sound with the time when it came. It is only in memory, and only for as long as the comparison takes.
    private final class Heard {
        private let lock = NSLock()
        private var parts: [(at: Double, sound: [Float])] = []
        func add(_ sound: [Float]) { lock.withLock { parts.append((now(), sound)) } }
        var first: Double? { lock.withLock { parts.first?.at } }
        var all: [(at: Double, sound: [Float])] { lock.withLock { parts } }
        /// The longest time without new sound.
        var longestGap: Double { let all = all; return zip(all, all.dropFirst()).map { $1.at - $0.at }.max() ?? 0 }
        func wait(until end: Double) async throws { while first == nil, now() < end { try await Task.sleep(for: .milliseconds(2)) } }
    }

    private func report(_ way: String, _ times: [Double]) {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return XCTFail("\(way): no sound came") }
        print(String(format: "SPEED | %@ | middle %.2f s | fastest %.2f | slowest %.2f | %d of %d | ", way, sorted[sorted.count / 2], sorted[0], sorted[sorted.count - 1], sorted.count, Self.runs) + times.map { String(format: "%.2f", $0) }.joined(separator: " "))
    }

    private func voiceProcessing(prepared: Bool) async throws -> [Double] {
        var times: [Double] = []
        for _ in 0..<Self.runs {
            let audio = LiveAudio(), heard = Heard()
            if prepared {
                _ = await audio.prepare()
                try await Task.sleep(for: .milliseconds(300))
            }
            let began = now()
            try await Task.detached { try audio.start { heard.add($0) } }.value
            try await heard.wait(until: began + 8)
            if let first = heard.first { times.append(first - began) }
            audio.stop()
            try await Task.sleep(for: .seconds(1))
        }
        return times
    }

    func test1AsToday() async throws { report("voice processing, not prepared", try await voiceProcessing(prepared: false)) }
    func test2Prepared() async throws { report("voice processing, prepared", try await voiceProcessing(prepared: true)) }

    /// A plain input starts at once, and voice processing is set up beside it. Then the talk goes on with that one.
    func test3PlainFirst() async throws {
        var plainTimes: [Double] = [], processedTimes: [Double] = []
        for run in 1...Self.runs {
            let plain = AVAudioEngine(), early = Heard(), late = Heard(), audio = LiveAudio(), changes = Heard()
            let watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: plain, queue: nil) { _ in changes.add([]) }
            let began = now()
            async let processed: Void = Task.detached { try audio.start { late.add($0) } }.value
            let input = plain.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { return XCTFail("No microphone") }
            let step = format.sampleRate / Double(micRate)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let data = buffer.floatChannelData else { return }
                early.add((0..<Int(Double(buffer.frameLength) / step)).map { data[0][Int(Double($0) * step)] })
            }
            try plain.start()
            try await early.wait(until: began + 8)
            try await processed
            try await late.wait(until: began + 8)
            // Both run for a moment, so that their sound can be compared.
            try await Task.sleep(for: .milliseconds(700))
            input.removeTap(onBus: 0)
            plain.stop()
            audio.stop()
            NotificationCenter.default.removeObserver(watch)
            if let first = early.first { plainTimes.append(first - began) }
            if let first = late.first { processedTimes.append(first - began) }
            print(String(format: "SPEED | plain first, run %d | plain after %.2f s | processed after %.2f s | longest gap in the plain sound %.2f s, in the processed %.2f s | plain input stopped by macOS: %d times | ",
                         run, (early.first ?? .nan) - began, (late.first ?? .nan) - began, early.longestGap, late.longestGap, changes.all.count) + Self.shift(early, late))
            try await Task.sleep(for: .seconds(1))
        }
        report("plain input", plainTimes)
        report("voice processing beside it", processedTimes)
    }

    /// How much later the same sound comes in the processed stream. At a handover that much is doubled, or lost if it is less than zero.
    private static func shift(_ early: Heard, _ late: Heard) -> String {
        /// The loudness of each 10 ms, by the time when it was there.
        func loudness(_ heard: Heard) -> [Int: Float] {
            var all: [Int: Float] = [:]
            for part in heard.all {
                for from in stride(from: 0, to: part.sound.count - 159, by: 160) {
                    let at = part.at - Double(part.sound.count - from) / Double(micRate)
                    all[Int(at * 100)] = log10(part.sound[from..<from + 160].reduce(1e-9) { $0 + $1 * $1 })
                }
            }
            return all
        }
        let a = loudness(early), b = loudness(late)
        var best = (shift: 0, fit: Float(-1))
        for shift in -30...30 {
            let pairs = b.compactMap { at, y in a[at - shift].map { ($0, y) } }
            guard pairs.count > 40 else { continue }
            let n = Float(pairs.count), mx = pairs.reduce(0) { $0 + $1.0 } / n, my = pairs.reduce(0) { $0 + $1.1 } / n
            let xy = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }, xx = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }, yy = pairs.reduce(0) { $0 + ($1.1 - my) * ($1.1 - my) }
            let fit = xy / max((xx * yy).squareRoot(), 1e-9)
            if fit > best.fit { best = (shift, fit) }
        }
        return best.fit < 0.5 ? String(format: "the shift is not clear, because the room was too quiet (%.2f)", best.fit) : "the same sound comes \(best.shift * 10) ms later"
    }

    /// If a setup that is kept all day changes something for other apps. It only reads the state of the devices.
    func test4WhatAKeptSetupChanges() async throws {
        func line() -> String { "microphone: \(Device.input.line) | speaker: \(Device.output.line)" }
        print("KEPT | before | \(line())")
        let audio = LiveAudio()
        _ = await audio.prepare()
        for second in [0, 2, 5, 15] {
            if second > 0 { try await Task.sleep(for: .seconds(second == 2 ? 2 : second == 5 ? 3 : 10)) }
            print("KEPT | \(second) s after the setup | \(line())")
        }
        audio.stop()
        try await Task.sleep(for: .seconds(1))
        print("KEPT | after | \(line())")
    }
}

/// What a kept setup costs, against the time before and after it. The microphone stays off and nothing plays. BLOOD_VOICE_KEEP is the
/// number of minutes with it, and it takes half of that before and after. Run `pmset -g assertions` beside it.
final class KeptSetupTests: XCTestCase {
    func testWhatAKeptSetupCosts() async throws {
        guard let minutes = ProcessInfo.processInfo.environment["BLOOD_VOICE_KEEP"].flatMap(Double.init) else { throw XCTSkip("Needs BLOOD_VOICE_KEEP=10") }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Problem("The app that runs this may not use the microphone. Nothing was started.") }
        func use() -> (cpu: Double, wakeups: UInt64, memory: UInt64) {
            var info = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
            var base = mach_timebase_info()
            mach_timebase_info(&base)
            return (Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9, info.ri_pkg_idle_wkups + info.ri_interrupt_wkups, info.ri_phys_footprint)
        }
        func watch(_ name: String, _ seconds: Double) async throws {
            let before = use(), began = now()
            var looks = 0, microphone = 0, speaker = 0
            while now() - began < seconds {
                try await Task.sleep(for: .seconds(1))
                looks += 1
                if Device.input.runs { microphone += 1 }
                if Device.output.runs { speaker += 1 }
            }
            let after = use(), took = now() - began
            print(String(format: "KEEP | %@ | %.0f s | CPU %.3f s for each minute | %.0f wakeups for each minute | memory %.1f MB | microphone in use in %d of %d looks, speaker in %d | ",
                         name, took, (after.cpu - before.cpu) / took * 60, Double(after.wakeups - before.wakeups) / took * 60, Double(after.memory) / 1_048_576, microphone, looks, speaker) + Device.output.line)
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        try await watch("before", minutes * 30)
        let audio = LiveAudio()
        print("KEEP | setup begins at \(Date())")
        _ = await audio.prepare()
        XCTAssertTrue(audio.isFresh)
        try await watch("with the setup", minutes * 60)
        XCTAssertTrue(audio.isFresh)
        audio.stop()
        print("KEEP | setup is gone at \(Date())")
        try await watch("after", minutes * 30)
    }
}

extension KeptSetupTests {
    /// The real setup, kept as the app does it. The microphone stays off and nothing plays.
    @MainActor func testTheRealSetupIsReady() async throws {
        guard ProcessInfo.processInfo.environment["BLOOD_VOICE_KEEP"] != nil else { throw XCTSkip("Needs BLOOD_VOICE_KEEP=1") }
        try XCTSkipIf(LiveAudio.microphoneRuns, "Another app uses the microphone.")
        let kept = KeptSound(microphoneRuns: { LiveAudio.microphoneRuns }) { LiveAudio(speed: $0) }, watch = SoundWatch(kept)
        for round in 1...3 {
            kept.keep(1)
            kept.talkEnded()
            for _ in 0..<50 { try await Task.sleep(for: .milliseconds(100)); XCTAssertFalse(LiveAudio.microphoneRuns); XCTAssertFalse(Self.usesSound) }
            let began = now(), audio = await kept.take(1)
            print(String(format: "KEEP | round %d | %@ in %.3f s", round, audio == nil ? "not ready" : "ready", now() - began))
            XCTAssertNotNil(audio)
            audio?.stop()
        }
        withExtendedLifetime(watch) {}
    }

    /// If macOS counts this program as one that uses a microphone or a speaker now. Then the devices would stay awake for it.
    private static var usesSound: Bool {
        func address(_ what: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
        var pid = getpid(), me = AudioObjectID(), size = UInt32(4), find = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        XCTAssertEqual(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &find, 4, &pid, &size, &me), 0)
        XCTAssertNotEqual(me, AudioObjectID(kAudioObjectUnknown), "macOS does not know this program yet")
        return [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput].contains { what in
            var runs = UInt32(), look = address(what)
            XCTAssertEqual(AudioObjectGetPropertyData(me, &look, 0, nil, &size, &runs), 0)
            return runs != 0
        }
    }
}

/// The state of a sound device, only read.
private struct Device {
    let id: AudioDeviceID
    static var input: Device { Device(kAudioHardwarePropertyDefaultInputDevice) }
    static var output: Device { Device(kAudioHardwarePropertyDefaultOutputDevice) }
    private init(_ which: AudioObjectPropertySelector) { id = Self.read(AudioObjectID(kAudioObjectSystemObject), which, AudioDeviceID(0)) }
    var runs: Bool { Self.read(id, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0 }
    var line: String {
        let type = Self.read(id, kAudioDevicePropertyTransportType, UInt32(0))
        let bluetooth = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(type)
        // A Bluetooth headset plays music at 44.1 or 48 kHz. At 24 kHz or less it is in the mode for calls.
        return "\(Self.name(id)), \(Int(Self.read(id, kAudioDevicePropertyNominalSampleRate, Float64(0)))) Hz, \(runs ? "in use" : "not in use")\(bluetooth ? ", Bluetooth" : "")"
    }
    private static func read<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ start: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = start, size = UInt32(MemoryLayout<T>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }
    private static func name(_ id: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr ? name?.takeRetainedValue() as String? ?? "unknown" : "unknown"
    }
}
