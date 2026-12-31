import AVFoundation

/// The heartbeat that tells when the microphone goes on and off. It is computed here, so there is no sound file.
enum Chime {
    static let rate = 48_000.0
    /// It wakes up: low, then higher with a bright edge.
    static let on = beat(0.45, [(0, 260, 147, 0.055, 0.02, body, 1), (0.15, 330, 220, 0.075, 0.02, body, 1), (0.15, 860, 880, 0.09, 0.01, glass, 0.45)])
    /// It goes to sleep.
    static let off = beat(0.45, [(0, 330, 220, 0.055, 0.02, body, 1), (0.17, 200, 110, 0.085, 0.03, body, 1)])

    /// One soft tap: a command was done, and the screen shows it. At the speed of the voice's sound.
    static let done = beat(0.12, [(0, 620, 520, 0.03, 0.01, body, 1)], rate: Double(speakerRate)).map { $0 * 0.5 }

    private typealias Tone = (at: Double, from: Double, to: Double, decay: Double, bend: Double, overtones: [(Double, Double)], level: Double)
    private static let body = [(1.0, 1.0), (2.0, 0.55), (3.0, 0.3), (4.0, 0.12)]
    private static let glass = [(1.0, 1.0), (2.0, 0.18), (3.01, 0.08)]

    /// Tones that slide from one pitch to another and fade.
    private static func beat(_ seconds: Double, _ tones: [Tone], rate: Double = Chime.rate) -> [Float] {
        var sound = [Double](repeating: 0, count: Int(rate * seconds))
        for tone in tones {
            var phase = 0.0
            for i in Int(tone.at * rate)..<sound.count {
                let t = Double(i - Int(tone.at * rate)) / rate
                phase += 2 * .pi * (tone.to + (tone.from - tone.to) * exp(-t / tone.bend)) / rate
                let loud = tone.level * min(1, t / 0.003) * exp(-t / tone.decay)
                sound[i] += loud * tone.overtones.reduce(0) { $0 + $1.1 * sin($1.0 * phase) }
            }
        }
        // No click at the end.
        let fade = Int(rate * 0.03)
        for k in 0..<fade { sound[sound.count - 1 - k] *= Double(k) / Double(fade) }
        // Both are equally loud.
        let peak = sound.map(abs).max()!
        let heard = sound.filter { abs($0) > 0.02 * peak }
        let gain = min(0.11 / (heard.reduce(0) { $0 + $1 * $1 } / Double(heard.count)).squareRoot(), 0.8 / peak)
        return sound.map { Float($0 * gain) }
    }

    static func buffer(_ sound: [Float]) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
        buffer.frameLength = AVAudioFrameCount(sound.count)
        buffer.floatChannelData![0].update(from: sound, count: sound.count)
        return buffer
    }

    /// Plays apart from the talk, on the Mac's default speaker, because the talk's own sound is already off then.
    @MainActor static func playOff() {
        player = try? AVAudioPlayer(data: wav(off))
        player?.play()
    }
    @MainActor private static var player: AVAudioPlayer?

    static func wav(_ sound: [Float]) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(sound.count * 2)
        data += Data("RIFF".utf8); add(size + 36); data += Data("WAVEfmt ".utf8); add(UInt32(16))
        add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        data += Data("data".utf8); add(size)
        for value in sound { add(Int16(max(-1, min(1, value)) * 32767)) }
        return data
    }
}
