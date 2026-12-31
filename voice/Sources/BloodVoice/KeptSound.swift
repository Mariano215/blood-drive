import AppKit
import CoreAudio

/// How the setup of the sound ended. It must never turn the microphone on.
enum SetupEnd { case ready, failed, microphoneRan }

/// What `KeptSound` needs of a setup, so that a test can use a stand-in.
protocol SoundSetup: AnyObject, Sendable {
    func prepare() async -> SetupEnd
    /// False if a speaker or a microphone changed since then.
    var isFresh: Bool { get }
    func stop()
}

extension LiveAudio: SoundSetup, @unchecked Sendable {}

/// Keeps the slow part of the sound setup ready while the talk shortcut is on, so that a talk starts quickly. The microphone is
/// off all the time. Without the shortcut it is ready only for a moment after the menu opens. If there is none, a talk makes its own.
@MainActor
final class KeptSound<Setup: SoundSetup> {
    private struct One { let setup: Setup, speed: Double, end: Task<SetupEnd, Never>; var ready: Double? }
    private var one: One?
    /// The speed of the setup that should be ready now, or nil if none may be kept.
    private var wanted: Double?
    private var talks = false, sleeps = false
    /// A setup turned the microphone on, so there is no other one until the devices change.
    private var isBlocked = false
    private var next: Task<Void, Never>?
    /// The last change of a speaker or microphone, or of the sleep of the Mac.
    private var changed = -Double.infinity
    /// A talk of this app was the last thing that happened, so the devices are as they were.
    private var afterTalk = false
    private let pause: Double, menuTime: Double, microphoneRuns: () -> Bool, make: (Double) -> Setup

    /// `pause` is the time without a change before a new setup, but right after a talk there is none if nothing changed. `menuTime` is how long one
    /// stays after the menu opened. Both in seconds.
    init(pause: Double = 1, menuTime: Double = 20, microphoneRuns: @escaping () -> Bool, make: @escaping (Double) -> Setup) {
        (self.pause, self.menuTime, self.microphoneRuns, self.make) = (pause, menuTime, microphoneRuns, make)
    }

    /// Call it when the settings, the shortcut or the permission can be different.
    func keep(_ speed: Double?) {
        guard speed != wanted else { if one == nil { later() }; return }
        wanted = speed
        letGo()
        later()
    }

    func menuOpened(_ speed: Double) {
        guard one == nil, !talks, !sleeps, !isBlocked, !microphoneRuns() else { return }
        setUp(speed)
        let mine = one?.setup
        Task {
            try? await Task.sleep(for: .seconds(menuTime))
            if one?.setup === mine, wanted != speed { letGo() }
        }
    }

    /// The setup for a talk that starts now, or nil if there is no good one. It waits for one that is under way.
    func take(_ speed: Double) async -> Setup? {
        talks = true
        next?.cancel()
        guard let taken = one else { return nil }
        one = nil
        if await taken.end.value == .ready, taken.speed == speed, taken.setup.isFresh { return taken.setup }
        stop(taken.setup)
        return nil
    }

    func talkEnded() { talks = false; afterTalk = now() - changed >= pause; later() }
    func devicesChanged() { isBlocked = false; settle(); letGo(); later() }
    /// Another program, such as a call or a talk in a terminal, began or ended to use the microphone.
    func microphoneChanged() {
        guard microphoneRuns() else { return later() }
        // So soon after a setup, it can be the setup itself. To be safe, there is no other one.
        if let one, one.ready.map({ now() - $0 < 2 }) ?? true { isBlocked = true }
        letGo()
    }
    func willSleep() { sleeps = true; next?.cancel(); letGo() }
    func didWake() { sleeps = false; settle(); letGo(); later() }
    private func settle() { changed = now(); afterTalk = false }

    private func later() {
        next?.cancel()
        guard wanted != nil, !talks, !sleeps, !isBlocked else { return }
        next = Task {
            if !afterTalk { try? await Task.sleep(for: .seconds(pause)) }
            guard !Task.isCancelled, let wanted, !talks, !sleeps, !isBlocked, one == nil, !microphoneRuns() else { return }
            setUp(wanted)
        }
    }

    private func setUp(_ speed: Double) {
        afterTalk = false
        let setup = make(speed), end = Task.detached { await setup.prepare() }
        one = One(setup: setup, speed: speed, end: end)
        Task {
            let end = await end.value
            if end == .microphoneRan { isBlocked = true }
            guard one?.setup === setup else { return }
            guard end == .ready else { return letGo() }
            one?.ready = now()
            // A speaker can go back to its other sample rate a moment after a talk.
            try? await Task.sleep(for: .seconds(pause))
            if one?.setup === setup, !setup.isFresh { letGo(); later() }
        }
    }

    private func letGo() {
        guard let old = one else { return }
        one = nil
        stop(old.setup)
    }

    /// Not here, because it waits for a setup that is under way.
    private func stop(_ setup: Setup) { Task.detached { setup.stop() } }
}

/// Tells `KeptSound` what happens to the devices and the Mac.
@MainActor
final class SoundWatch {
    private var microphone = AudioDeviceID()
    private var microphoneListener: AudioObjectPropertyListenerBlock?
    private let kept: KeptSound<LiveAudio>

    init(_ kept: KeptSound<LiveAudio>) {
        self.kept = kept
        for var address in LiveAudio.defaults {
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.follow(); self?.kept.devicesChanged() }
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.kept.willSleep() } }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.kept.didWake() } }
        follow()
    }

    private func follow() {
        var address = LiveAudio.running
        if let microphoneListener { AudioObjectRemovePropertyListenerBlock(microphone, &address, .main, microphoneListener) }
        microphone = LiveAudio.devices[1]
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.kept.microphoneChanged() } }
        microphoneListener = block
        AudioObjectAddPropertyListenerBlock(microphone, &address, .main, block)
    }
}
