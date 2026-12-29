import AudioCommon
import AVFoundation
import Foundation

/// A speaker without sound. It uses up samples in real time and notes when it was loud,
/// so it measures when a person would hear the answer start and stop.
final class SilentSpeaker: Speaker {
    private let lock = NSLock()
    private var queued: [Float] = []
    private var holding = false
    private var loudTimes: [Double] = []
    private var timer: DispatchSourceTimer?
    private var consumed = 0
    private let begin = now()
    /// What the microphone hears of this speaker, at 24 kHz. Nil without an echo.
    private var echo: [Float]?
    private var echoStarted = false
    private let echoDelay: Int
    private let echoPart = ProcessInfo.processInfo.environment["BLOOD_VOICE_ECHO_PART"].flatMap(Float.init) ?? 0.4

    /// `BLOOD_VOICE_ECHO=250` sends the answers back into the microphone 250 ms later, as a Bluetooth speaker does.
    /// `BLOOD_VOICE_ECHO_PART` says how much of the sound comes back: 0.4 is a loud speaker without any echo cancellation.
    init(echoAfter ms: Int? = ProcessInfo.processInfo.environment["BLOOD_VOICE_ECHO"].flatMap(Int.init)) {
        echoDelay = (ms ?? 0) * speakerRate / 1000
        echo = ms == nil ? nil : [Float](repeating: 0, count: echoDelay)
    }

    /// The echo for the next `count` samples of the microphone, at 16 kHz.
    func takeEcho(_ count: Int) -> [Float] {
        lock.withLock {
            // The microphone starts later than the speaker, and the delay counts from there.
            if !echoStarted, let all = echo { echo = Array(all.suffix(echoDelay)); echoStarted = true }
            guard let all = echo, all.count > count * 3 / 2 else { return [Float](repeating: 0, count: count) }
            echo!.removeFirst(count * 3 / 2)
            return (0..<count).map { i in echoPart * (i % 2 == 0 ? all[i * 3 / 2] : (all[i * 3 / 2] + all[i * 3 / 2 + 1]) / 2) }
        }
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .init(label: "silent", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .nanoseconds(0))
        timer.setEventHandler { [self] in lock.withLock {
            let due = Int((now() - begin) * Double(speakerRate)) - consumed
            consumed += due
            let part = queued.prefix(holding ? 0 : due)
            queued.removeFirst(part.count)
            echo?.append(contentsOf: part + [Float](repeating: 0, count: max(0, due - part.count)))
            if part.contains(where: { abs($0) > 0.01 }) { loudTimes.append(now()) }
        } }
        timer.resume()
        self.timer = timer
    }

    func play(_ samples: [Float]) { lock.withLock { queued += samples } }
    func flush() { lock.withLock { queued = [] } }
    func hold() { lock.withLock { holding = true } }
    func release() { lock.withLock { holding = false } }

    func firstLoud(after time: Double) -> Double? { lock.withLock { loudTimes.first { $0 > time } } }
    /// The last loud moment before the first gap of 300 ms.
    func lastLoud(after time: Double) -> Double? {
        lock.withLock {
            var last: Double?
            for t in loudTimes where t > time - 0.3 {
                if let l = last, t - l > 0.3 { return l }
                last = t
            }
            return last
        }
    }
    func playing(within seconds: Double) -> Bool { quietFor() < max(seconds, 0.05) }
    func quietFor() -> Double { lock.withLock { now() - (loudTimes.last ?? 0) } }
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

/// Plays three spoken questions in turn, each with the same interruption, to an engine, `count` times.
func bench(_ make: (SilentSpeaker) throws -> Engine, label: String, count: Int) async throws {
    let questions = try ["tides", "moon", "bread"].map(recording)
    let cut = try recording("stop")
    let speaker = SilentSpeaker()
    speaker.start()
    let engine = try make(speaker)
    try await engine.start()
    let mic = FakeMic(engine, speaker)
    mic.start()
    var answers: [Double] = [], stops: [Double] = []
    for i in 1...count {
        try await Task.sleep(for: .seconds(1))
        let asked = await mic.say(questions[(i - 1) % questions.count]).end
        mark("question sent, it ended at \(asked)")
        guard let first = await wait(15, { speaker.firstLoud(after: asked) }) else {
            print("run \(i): no answer in 15 seconds")
            continue
        }
        try await Task.sleep(for: .seconds(2))
        guard speaker.quietFor() < 0.5 else {
            print("run \(i): answer after \(ms(first - asked)), but it was too short to interrupt")
            answers.append(first - asked)
            continue
        }
        let began = await mic.say(cut).start
        try await Task.sleep(for: .seconds(1))
        let stop = max(0, (speaker.lastLoud(after: began) ?? began) - began)
        answers.append(first - asked)
        stops.append(stop)
        print("run \(i): answer after \(ms(first - asked)), silent \(ms(stop)) after the interruption began")
        _ = await wait(10) { speaker.quietFor() > 1.5 ? true : nil }
    }
    mic.stop()
    await engine.close()
    print("\(label): answer median \(ms(median(answers))), worst \(ms(answers.max() ?? .nan)); " +
          "stop median \(ms(median(stops))), worst \(ms(stops.max() ?? .nan)); \(answers.count) of \(count) answered")
}

/// Talks through the real speaker and listens with the real microphone, but puts recorded questions into its sound.
/// So it finds an echo of this speaker without a person: no line "You:" may have words that Blood Drive said.
func echoTest(_ make: (Speaker) throws -> Engine) async throws {
    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Problem("The microphone is not allowed.") }
    let audio = LiveAudio()
    let engine = try make(audio)
    engine.onNotice = { log("notice: \($0)") }
    try await engine.start()
    let lock = NSLock()
    var pending: [Float] = [], loudest: Float = 0, tail = 0.0, chunks = 0, loudChunks = 0
    try audio.start { mic in
        let sound = lock.withLock { () -> [Float] in
            if !audio.playing(within: 0), pending.isEmpty, audio.playing(within: 1.5), mic.contains(where: { abs($0) > 0.05 }) { tail = max(tail, audio.quietTime()) }
            if audio.playing(within: 0) { chunks += 1; if mic.contains(where: { abs($0) > 0.03 }) { loudChunks += 1 } }
            if audio.playing(within: 0.3) { loudest = max(loudest, mic.map(abs).max() ?? 0) }
            let part = Array(pending.prefix(mic.count))
            pending.removeFirst(part.count)
            return zip(mic, part + [Float](repeating: 0, count: mic.count - part.count)).map(+)
        }
        engine.hear(sound)
    }
    func say(_ name: String) async throws {
        let samples = try recording(name)
        log("test: say \(name)")
        lock.withLock { pending = samples }
        try await Task.sleep(for: .seconds(Double(samples.count) / Double(micRate)))
    }
    try await Task.sleep(for: .seconds(1))
    for question in ["tides", "moon"] {
        // Once to the end, and once with an interruption.
        try await say(question)
        _ = await wait(6) { audio.playing(within: 0) ? true : nil }
        _ = await wait(20) { audio.playing(within: 3) ? nil : true }
        log("test: the answer ended by itself, loudest echo \(lock.withLock { loudest }), an echo in \(lock.withLock { loudChunks * 100 / max(chunks, 1) })% of the time, last echo \(ms(lock.withLock { tail })) after the end")
        try await say(question)
        _ = await wait(6) { audio.playing(within: 0) ? true : nil }
        try await Task.sleep(for: .seconds(2))
        let start = now()
        try await say("stop")
        _ = await wait(6) { audio.playing(within: 0) ? nil : true }
        log("test: quiet \(ms(now() - start)) after the interruption began")
        _ = await wait(8) { audio.playing(within: 3) ? nil : true }
    }
    audio.stop()
    await engine.close()
    log("test: done")
}

/// Sends sound in real time, and silence when nobody talks, like a real microphone.
private final class FakeMic {
    private let engine: Engine
    private let lock = NSLock()
    private var pending: [Float] = []
    private var timer: DispatchSourceTimer?
    private let speaker: SilentSpeaker
    init(_ engine: Engine, _ speaker: SilentSpeaker) { self.engine = engine; self.speaker = speaker }

    func start() {
        let step = micRate / 50
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .init(label: "mic", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .nanoseconds(0))
        timer.setEventHandler { [self] in
            let part = lock.withLock { () -> [Float] in
                let part = Array(pending.prefix(step))
                pending.removeFirst(part.count)
                return part
            }
            engine.hear(zip(part + [Float](repeating: 0, count: step - part.count), speaker.takeEcho(step)).map(+))
        }
        timer.resume()
        self.timer = timer
    }

    func stop() { timer?.cancel() }

    /// Returns when the speech began and ended.
    func say(_ samples: [Float]) async -> (start: Double, end: Double) {
        let start = now()
        lock.withLock { pending = samples }
        _ = await wait(60) { self.lock.withLock { self.pending.isEmpty } ? true : nil }
        return (start, start + Double(samples.count) / Double(micRate))
    }
}

/// A recording in Recordings, without the silence at both ends. Both modes hear the same files.
private func recording(_ name: String) throws -> [Float] {
    guard let file = Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Recordings") else { throw Problem("Missing recording \(name).") }
    let samples = try AudioFileLoader.load(url: file, targetSampleRate: micRate)
    guard let first = samples.firstIndex(where: { abs($0) > 0.01 }), let last = samples.lastIndex(where: { abs($0) > 0.01 })
    else { throw Problem("The recording \(name) is silent.") }
    return Array(samples[first...last])
}

private func wait<T>(_ seconds: Double, _ value: () -> T?) async -> T? {
    let end = now() + seconds
    while now() < end {
        if let v = value() { return v }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
}

private func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return .nan }
    let v = values.sorted()
    return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
}

private func ms(_ seconds: Double) -> String { seconds.isNaN ? "none" : "\(Int((seconds * 1000).rounded())) ms" }
