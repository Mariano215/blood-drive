import Foundation
import KokoroTTS
import PocketTTS

/// A voice that the Settings window offers. Only the English ones, because Blood Drive speaks English.
struct VoiceChoice: Hashable {
    let id: String
    let group: String
    var name: String { (id.split(separator: "_").last.map(String.init) ?? id).capitalized }

    static let all = [VoiceChoice(id: PocketTTSModel.defaultVoice, group: "Starts fastest")]
        + make("af", "American, female", "alloy aoede bella heart jessica kore nicole nova river sarah sky")
        + make("am", "American, male", "adam echo eric fenrir liam michael onyx puck santa")
        + make("bf", "British, female", "alice emma isabella lily")
        + make("bm", "British, male", "daniel fable george lewis")

    private static func make(_ prefix: String, _ group: String, _ names: String) -> [VoiceChoice] {
        names.split(separator: " ").map { VoiceChoice(id: "\(prefix)_\($0)", group: group) }
    }
}

/// The voices that run on this Mac.
enum LocalVoice {
    /// Streams its sound, so it starts soonest. One voice, "alba".
    case pocket(PocketTTSModel)
    /// About 50 voices. It makes each piece whole before any of it can play.
    case kokoro(KokoroTTSModel, name: String, speed: Double)

    static func load(_ name: String, speed: Double = 1) async throws -> LocalVoice {
        if name == PocketTTSModel.defaultVoice {
            let model = try await Saved.load(PocketTTSModel.defaultModelId) { try await PocketTTSModel.fromPretrained(offlineMode: $1, downloadOptions: $0) }
            try await model.generateStreaming(text: "Hello.") { _ in }
            return .pocket(model)
        }
        let model = try await kokoro()
        guard model.availableVoices.contains(name) else {
            let all = ([PocketTTSModel.defaultVoice] + model.availableVoices).joined(separator: ", ")
            throw Problem("No local voice is called \(name). Voices: \(all)")
        }
        return .kokoro(model, name: name, speed: speed)
    }

    /// The same model with another voice or speed, or nil if that needs the other model. Loading takes seconds.
    func changed(to name: String, speed: Double) -> LocalVoice? {
        switch self {
        case .pocket: name == PocketTTSModel.defaultVoice ? self : nil
        case .kokoro(let model, _, _): model.availableVoices.contains(name) ? .kokoro(model, name: name, speed: speed) : nil
        }
    }

    /// "alba" has no speed of its own, so the speaker plays it faster or slower at the same pitch.
    static func speakerSpeed(_ settings: Settings) -> Double {
        settings.mode == .local && settings.localVoice == PocketTTSModel.defaultVoice ? settings.localSpeed : 1
    }

    // Never the GPU: on macOS 27.2 this model stops the whole program there.
    private static func kokoro(warmUp: Bool = true) async throws -> KokoroTTSModel {
        let model = try await Saved.load(KokoroTTSModel.defaultModelId) {
            try await KokoroTTSModel.fromPretrained(offlineMode: $1, computeUnits: .cpuAndNeuralEngine, downloadOptions: $0, warmUp: warmUp)
        }
        model.addPronunciations(Said.names)
        return model
    }

    static func names() async throws -> [String] {
        let model = try await kokoro(warmUp: false)
        return [PocketTTSModel.defaultVoice] + model.availableVoices
    }

    /// Hands over sound as soon as it is ready. Stops early when `take` returns false.
    func speak(_ text: String, take: ([Float]) -> Bool) async throws {
        switch self {
        case .pocket(let model):
            do {
                try await model.generateStreaming(text: text) { chunk in
                    if !take(chunk.samples) { throw CancellationError() }
                }
            } catch is CancellationError {}
        case .kokoro(let model, let name, let speed):
            _ = take(try model.synthesize(text: Said.words(text), voice: name, speed: Float(speed)))
        }
    }
}
