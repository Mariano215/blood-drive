import AudioCommon
import Foundation
import SpeechVAD

/// One way to talk. Both ways hear the same sound and speak through the same speaker,
/// so they can be measured the same way.
protocol Engine: AnyObject {
    func start() async throws
    /// Takes microphone sound, mono at 16 kHz.
    func hear(_ samples: [Float])
    func close() async
    /// The Mac plays through another speaker now, or the microphone changed.
    func devicesChanged()
    /// Called if the session ends by itself, so that the microphone goes off too. The text says what went wrong.
    var onEnd: (String?) -> Void { get set }
    /// Called with a sentence for the user when the talk goes on in another way.
    var onNotice: (String) -> Void { get set }
    /// Called with each sentence of the user, as it was understood. It is only shown, and never saved.
    var onHeard: (String) -> Void { get set }
    /// It listens, but the first answer still waits for the AI model.
    var isLoading: Bool { get }
    /// The microphone is off, but what the user said until now still gets its answer.
    func finishHearing()
    /// Something is still to be heard, answered, done, or asked on the screen.
    var isBusy: Bool { get }
}

extension Engine { var isLoading: Bool { false } }

/// Returns when nothing is left of a talk whose microphone is off: no answer, no action and no question, for a second.
func untilDone(_ engine: Engine, _ speaker: Speaker) async {
    var last = now()
    while now() - last < 1, !Task.isCancelled {
        if engine.isBusy || speaker.playing(within: 0) { last = now() }
        try? await Task.sleep(for: .milliseconds(50))
    }
}

/// The last resort against an echo: hears nothing while Blood Drive talks, and for a second after it.
final class DeafWhileTalking {
    static func notice(_ settings: Settings) -> String {
        let keys = settings.stopShortcut.text.split(separator: "+").map(\.capitalized).joined(separator: " ")
        return "By the way, I can hear myself on this speaker, so I don't listen while I talk. To interrupt me, press \(keys)."
    }
    /// Said once for each speaker, also when the app starts again. After that, only the menu says it.
    static func told(_ speaker: Speaker, in store: UserDefaults = .standard) -> Bool { all(store).contains(speaker.device) }
    static func tell(_ speaker: Speaker, in store: UserDefaults = .standard) {
        if !told(speaker, in: store) { store.set(all(store) + [speaker.device], forKey: "toldSpeakers") }
    }
    private static func all(_ store: UserDefaults) -> [String] { store.stringArray(forKey: "toldSpeakers") ?? [] }
    private let lock = NSLock()
    private var on = false
    private var measured = 0, loud = 0
    /// Called when it listens all the time again, because these are headphones.
    var ended: () -> Void = {}
    var isOn: Bool { lock.withLock { on } }

    /// After a change of speaker, the rule is about the new one. Returns true if it starts to be deaf.
    func follow(_ speaker: Speaker) -> Bool {
        if speaker.playsLate { return start() }
        if lock.withLock({ defer { on = false }; return on }) { ended() }
        return false
    }

    /// True the first time.
    func start() -> Bool { lock.withLock { defer { on = true }; return !on } }

    /// Headphones can be on Bluetooth too, but the microphone hardly hears them. So it measures the answers,
    /// and listens again after three seconds of them without an echo.
    func pass(_ samples: [Float], _ speaker: Speaker) -> [Float] {
        guard isOn, speaker.playing(within: 1) else { return samples }
        if speaker.playing(within: 0) {
            measured += samples.count
            if samples.contains(where: { abs($0) > 0.03 }) { loud += samples.count }
            if measured >= 3 * micRate {
                if loud * 10 < measured { lock.withLock { on = false }; ended() }
                measured = 0
                loud = 0
            }
        }
        return [Float](repeating: 0, count: samples.count)
    }
}

/// Finds when the user starts to talk and when they pause.
final class Ear {
    private let vad: StreamingVADProcessor
    private let turnModel: SmartTurnModel?
    private var recent: [Float] = []
    var started: () -> Void = {}
    /// The value says if the user sounds finished. It is always true without the turn model.
    var paused: (Bool) -> Void = { _ in }

    static func load(turns: Bool) async throws -> Ear {
        let (model, turnModel) = try await models(turns: turns)
        return Ear(model, turnModel)
    }

    static func models(turns: Bool) async throws -> (SileroVADModel, SmartTurnModel?) {
        // Core ML, because the library's other engine needs its own GPU shader file.
        let model = try await Saved.load(SileroVADModel.defaultCoreMLModelId) { try await SileroVADModel.fromPretrained(engine: .coreml, offlineMode: $1, downloadOptions: $0) }
        let turnModel = turns ? try await Saved.load(SmartTurnModel.defaultModelId) { try await SmartTurnModel.fromPretrained(offlineMode: $1, downloadOptions: $0) } : nil
        try turnModel?.prewarm()
        return (model, turnModel)
    }

    init(_ model: SileroVADModel, _ turnModel: SmartTurnModel?) {
        var config = VADConfig.sileroDefault
        // Short enough to interrupt fast, long enough to ignore a click.
        config.minSpeechDuration = 0.12
        config.minSilenceDuration = 0.2
        vad = StreamingVADProcessor(model: model, config: config)
        self.turnModel = turnModel
    }

    func hear(_ samples: [Float]) {
        if turnModel != nil {
            recent += samples
            if recent.count > SmartTurnModel.windowSamples { recent.removeFirst(recent.count - SmartTurnModel.windowSamples) }
        }
        for event in vad.process(samples: samples) {
            switch event {
            case .speechStarted: started()
            case .speechEnded:
                let done = try? turnModel?.turnCompleteProbability(audio: recent, sampleRate: micRate)
                mark("pause, finished: \(done.map { "\($0)" } ?? "not asked")")
                paused(done.map { $0 >= SmartTurnModel.defaultThreshold } ?? true)
            }
        }
    }
}
