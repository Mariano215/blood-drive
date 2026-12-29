import AVFoundation
import CoreAudio
import Foundation

let speakerRate = 24_000
let micRate = 16_000

protocol Speaker: AnyObject {
    /// Queues mono sound at 24 kHz.
    func play(_ samples: [Float])
    /// Drops all queued sound at once.
    func flush()
    /// Silent at once, but keeps the queued sound until `release` or `flush`.
    func hold()
    func release()
    /// True while sound plays, and for `seconds` after it.
    func playing(within seconds: Double) -> Bool
    /// True for a speaker that plays too late for macOS to remove its echo.
    var playsLate: Bool { get }
    /// The same each time that this device is used.
    var device: String { get }
}

extension Speaker {
    var playsLate: Bool { false }
    var device: String { "" }
}

/// The microphone and the speaker on one engine, with Apple's echo cancellation,
/// so the assistant does not hear itself.
final class LiveAudio: Speaker {
    let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    // Apart from the voice, so that the heartbeat does not count as talking.
    private let chime = AVAudioPlayerNode()
    private let pace: AVAudioUnitTimePitch?
    private var holding = false
    private var heard: (([Float]) -> Void)?
    private var tapped = false
    // Starts and stops go one after another here, never on `queue`, because the microphone's thread can wait for `queue`.
    private let control = DispatchQueue(label: "audio control", qos: .userInitiated)
    private var stopped = false
    private var observer: NSObjectProtocol?
    private var follower: AudioObjectPropertyListenerBlock?
    /// Called when the Mac has another default speaker or microphone. macOS moves the sound there by itself.
    var devicesChanged: () -> Void = {}
    private let lock = NSLock()
    private var lastHeard = -Double.infinity

    /// True only while sound really arrives from the microphone. Silence in the room is sound too.
    var hears: Bool { lock.withLock { now() - lastHeard < 0.7 } }
    // Used on queue only. Sound from before a flush no longer counts.
    private var waiting = 0
    private var flushes = 0
    private let queue = DispatchQueue(label: "speaker", qos: .userInteractive)
    private let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(speakerRate), channels: 1, interleaved: false)!
    private var toSpeaker: AVAudioConverter!
    private let talking: Talking

    /// `speed` changes how fast sound plays, at the same pitch. `talks` hears when sound starts and stops.
    init(speed: Double = 1, talks: @escaping (Bool) -> Void = { _ in }) {
        talking = Talking(talks)
        pace = speed == 1 ? nil : AVAudioUnitTimePitch()
        pace?.rate = Float(speed)
    }

    /// Hears when sound starts and stops. Set it before the start.
    var talks: (Bool) -> Void {
        get { talking.changed }
        set { talking.changed = newValue }
    }

    private var preparedFor: [AudioDeviceID]?

    /// The slow part of the setup, before the user clicks. It never starts the engine, so the microphone stays off.
    func prepare() {
        control.async { [self] in
            guard !stopped, heard == nil else { return }
            do {
                let before = Self.microphoneRuns
                try engine.inputNode.setVoiceProcessingEnabled(true)
                engine.prepare()
                preparedFor = Self.devices
                // It never should. But nobody clicked yet, so this is checked and not only assumed.
                if !before, Self.microphoneRuns {
                    log("The setup turned the microphone on, so it is dropped.")
                    preparedFor = nil
                    engine.reset()
                    try engine.inputNode.setVoiceProcessingEnabled(false)
                } else { log("The sound is set up, and the microphone is \(before ? "used by another app" : "off").") }
            } catch { log("The sound could not be prepared: \(error)") }
        }
    }

    /// False if the speaker or the microphone changed after `prepare`. A new one is safer then.
    var isFresh: Bool { control.sync { preparedFor == Self.devices } }

    /// If any app uses the default microphone now.
    private static var microphoneRuns: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var runs = UInt32(), size = UInt32(4)
        AudioObjectGetPropertyData(devices[1], &address, 0, nil, &size, &runs)
        return runs != 0
    }

    private static var devices: [AudioDeviceID] {
        defaults.map {
            var address = $0, device = AudioDeviceID(), size = UInt32(4)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
            return device
        }
    }

    /// The heartbeat for "I listen now".
    func playChime() {
        control.async { [self] in
            guard !stopped, engine.isRunning else { return }
            chime.scheduleBuffer(Chime.buffer(Chime.on))
            chime.play()
        }
    }

    /// The speaker only, for a sample.
    func startSpeaker(volume: Float = 1) throws {
        try control.sync {
            engine.mainMixerNode.outputVolume = volume
            try connectSpeaker()
            watch()
        }
    }

    /// macOS stops the engine when a device changes, such as a Bluetooth speaker that wakes up, and never starts it again.
    private func watch() {
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.control.async { [weak self] in self?.restart() }
        }
    }

    private static let defaults = [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice].map {
        AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func follow() {
        log("Speaker: \(Self.speakerName)")
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, !stopped else { return }
            log("Speaker: \(Self.speakerName)")
            devicesChanged()
        }
        follower = block
        for var address in Self.defaults { AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, control, block) }
    }

    private static var speakerName: String {
        var address = defaults[0], device = AudioDeviceID(), size = UInt32(4)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr ? name?.takeRetainedValue() as String? ?? "unknown" : "unknown"
    }

    private func restart() {
        guard !stopped, !engine.isRunning else { return }
        log("The sound devices changed, so the microphone and the speaker start again.")
        // The sound that was queued is gone.
        flush()
        do {
            if heard != nil { try connectMicrophone() }
            try connectSpeaker()
        } catch {
            log("They did not start: \(error)")
            engine.stop()
            control.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.restart() }
        }
    }

    private func connectSpeaker() throws {
        engine.attach(chime)
        engine.connect(chime, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: Chime.rate, channels: 1))
        engine.attach(node)
        if let pace {
            engine.attach(pace)
            engine.connect(node, to: pace, format: nil)
            engine.connect(pace, to: engine.mainMixerNode, format: nil)
        } else { engine.connect(node, to: engine.mainMixerNode, format: nil) }
        guard let converter = AVAudioConverter(from: source, to: node.outputFormat(forBus: 0)) else { throw Problem("No usable speaker.") }
        if !engine.isRunning { try engine.start() }
        queue.sync {
            toSpeaker = converter
            if !holding { node.play() }
        }
    }

    /// Returns when everything that was queued has played, or when the task is cancelled.
    /// It counts by itself, because the player does not always report sound that a stop dropped.
    func finish() async {
        while !Task.isCancelled, queue.sync(execute: { waiting }) > 0 { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func start(heard: @escaping ([Float]) -> Void) throws {
        try control.sync {
            self.heard = heard
            if !engine.inputNode.isVoiceProcessingEnabled { try engine.inputNode.setVoiceProcessingEnabled(true) }
            watch()
            follow()
            try connectMicrophone()
            try connectSpeaker()
        }
    }

    private func connectMicrophone() throws {
        let input = engine.inputNode
        if tapped { input.removeTap(onBus: 0); tapped = false }
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hardware.sampleRate, channels: 1, interleaved: false),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(micRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target)
        else { throw Problem("No usable microphone. Check the microphone permission for the app that runs this.") }
        tapped = true
        input.installTap(onBus: 0, bufferSize: 1024, format: hardware) { [weak self] buffer, _ in
            guard let self else { return }
            lock.withLock { self.lastHeard = now() }
            guard let data = buffer.floatChannelData, let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return }
            copy.frameLength = buffer.frameLength
            copy.floatChannelData![0].update(from: data[0], count: Int(buffer.frameLength))
            if let out = convert(copy, with: converter), out.frameLength > 0 {
                heard?(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))))
            }
        }
        // With voice processing, the output rate settles only after the start, so the player comes second.
        try engine.start()
    }

    func play(_ samples: [Float]) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        let loud = samples.contains { abs($0) > 0.01 }
        queue.async { [self] in
            guard let out = convert(buffer, with: toSpeaker) else { return }
            waiting += 1
            let mine = flushes
            let played = talking.queued(loud: loud)
            node.scheduleBuffer(out, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                played()
                self?.queue.async { [weak self] in if let self, flushes == mine { waiting -= 1 } }
            }
        }
    }

    func flush() {
        queue.sync {
            flushes += 1
            waiting = 0
            node.stop()
            pace?.reset()
            if !holding, engine.isRunning { node.play() }
            talking.flushed()
        }
    }

    /// A Bluetooth or AirPlay speaker. A headset that is also the microphone has no such echo.
    var playsLate: Bool {
        func transport(_ which: AudioObjectPropertySelector) -> (AudioDeviceID, UInt32) {
            var device = AudioDeviceID(), type = UInt32(), size = UInt32(4)
            var address = AudioObjectPropertyAddress(mSelector: which, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
            address.mSelector = kAudioDevicePropertyTransportType
            size = 4
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &type)
            return (device, type)
        }
        let late = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeAirPlay]
        let input = transport(kAudioHardwarePropertyDefaultInputDevice).1
        return late.contains(transport(kAudioHardwarePropertyDefaultOutputDevice).1) && !late.contains(input)
    }

    var device: String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(Self.devices[0], &address, 0, nil, &size, &uid) == 0 else { return "" }
        return uid.map { $0.takeRetainedValue() as String } ?? ""
    }

    func playing(within seconds: Double) -> Bool { talking.playing(within: seconds) }
    func quietTime() -> Double { talking.quietTime() }
    func hold() { queue.sync { holding = true; node.pause(); talking.hold(true) } }
    func release() { queue.sync { holding = false; if engine.isRunning { node.play() }; talking.hold(false) } }

    func stop() {
        control.sync {
            stopped = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let follower {
                for var address in Self.defaults { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, control, follower) }
            }
            follower = nil
            if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
            engine.stop()
        }
    }
}

private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
    let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
    let room = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return nil }
    var given = false
    var error: NSError?
    converter.convert(to: out, error: &error) { _, status in
        status.pointee = given ? .noDataNow : .haveData
        defer { given = true }
        return given ? nil : buffer
    }
    return error == nil ? out : nil
}
