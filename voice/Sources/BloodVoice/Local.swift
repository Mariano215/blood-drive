import AudioCommon
import Foundation
import ParakeetStreamingASR
import SpeechVAD

/// The speech models stay in memory between talks, because loading them takes seconds. They hear nothing by themselves.
actor LocalModels {
    static let shared = LocalModels()

    struct Speech {
        let detector: SileroVADModel
        let turns: SmartTurnModel
        let recognizer: ParakeetStreamingASRModel
        /// Each talk gets a detector that knows nothing of the talk before.
        func ear() -> Ear { Ear(detector.makeIndependentStream(), turns) }
    }

    private var speech: Speech?
    private var voice: LocalVoice?
    private var last: Task<Void, Never>?

    /// One load at a time, so that a click during the first load waits for it and does not start another.
    func load(_ settings: Settings) async throws -> (Speech, LocalVoice) {
        let before = last
        let mine = Task { () throws -> (Speech, LocalVoice) in
            await before?.value
            return try await self.loadNow(settings)
        }
        last = Task { _ = await mine.result }
        return try await mine.value
    }

    private func loadNow(_ settings: Settings) async throws -> (Speech, LocalVoice) {
        if speech == nil {
            log("Loading the speech models. The first time downloads about 470 MB.")
            let (detector, turns) = try await Ear.models(turns: true)
            // The Neural Engine, because other programs often keep the GPU busy. On a busy GPU the last
            // words took about 270 ms, against 7 ms here. The library only takes this from the environment.
            setenv(CoreMLComputeUnitsResolver.envKey, "ane", 1)
            defer { unsetenv(CoreMLComputeUnitsResolver.envKey) }
            let recognizer = try await Saved.load(ParakeetStreamingASRModel.defaultModelId) { options, _ in
                try await ParakeetStreamingASRModel.fromPretrained(downloadOptions: options)
            }
            try recognizer.warmUp()
            speech = Speech(detector: detector, turns: turns!, recognizer: recognizer)
        }
        if let same = voice?.changed(to: settings.localVoice, speed: settings.localSpeed) { voice = same }
        else { voice = try await LocalVoice.load(settings.localVoice, speed: settings.localSpeed) }
        return (speech!, voice!)
    }
}

/// Speech to text, the model and the voice, all on this Mac.
final class LocalEngine: Engine {
    private let settings: Settings
    private let speaker: Speaker
    private let control: Control
    private let chat: Chat

    private var ear: Ear!
    private var recognizer: ParakeetStreamingASRModel!
    private var voice: LocalVoice!

    private let earQueue = DispatchQueue(label: "ear", qos: .userInteractive)
    private let textQueue = DispatchQueue(label: "text", qos: .userInteractive)

    // Used on earQueue only.
    private var talking = false
    private var recent: [Float] = []
    // Used on textQueue only.
    private var session: StreamingSession?
    private var finals: [String] = []
    /// The last stretch of talk that had words in it.
    private var wordsIn = 0

    /// How long a pause must last when the user does not sound finished.
    private static let unsurePause = 0.5

    private let lock = NSRecursiveLock()
    /// Goes up each time the user makes a sound. The answer waits until it is clear if that was words.
    private var talk = 0
    private var held = false
    /// Goes up each time the user says words. Work from an older turn is dropped.
    private var turn = 0
    private var answer: Task<Void, Never>?
    /// What the user said in a turn that has no sound or action yet. If they go on talking,
    /// it was only a pause, so the next text is added to this one.
    private var unanswered = ""
    /// What Blood Drive said since it was last quiet.
    private var said = ""
    /// This stretch of sound began while Blood Drive talked, so it can be the echo.
    private var maybeEcho = false
    /// An echo came through in this talk. From then on, a sound alone does not hold the answer, only words do,
    /// or the answer would stop at each of its own words.
    private var echoes = false
    /// Turns in a row that began while Blood Drive talked. Many of them mean that the echo gets through as words.
    private var overAnswer = 0
    private let deaf = DeafWhileTalking()
    private var notice: String?
    private var loading = true
    private var saidLoading = false
    static let loadingText = "One moment, I'm still loading."
    /// How long after the end the last echo can begin, with the time that the detector needs.
    private static let echoTail = 0.5

    init(_ settings: Settings, speaker: Speaker, control: Control) {
        self.settings = settings
        self.speaker = speaker
        self.control = control
        chat = Chat(model: settings.llm, mode: .local, meter: Meter(path: Settings.socket))
        control.session = chat.session
    }

    func start() async throws {
        mark("start")
        let (speech, voice) = try await LocalModels.shared.load(settings)
        ear = speech.ear()
        recognizer = speech.recognizer
        self.voice = voice
        mark("speech ready")
        // The microphone doesn't wait for this. The first answer does, but talking takes longer than loading.
        Task { [weak self, chat] in
            do {
                try await chat.warmUp()
                mark("model ready")
                self?.lock.withLock { self?.loading = false }
            } catch { self?.onEnd("\(error)") }
        }
        // A pause at each word of its own would cut the answer into pieces.
        deaf.ended = { [unowned self] in onNotice("") }
        devicesChanged()
        ear.started = { [unowned self] in heardSpeech() }
        ear.paused = { [unowned self] done in finishTurn(done) }
    }

    var onEnd: (String?) -> Void = { _ in }
    var onNotice: (String) -> Void = { _ in }
    var onHeard: (String) -> Void = { _ in }
    var isLoading: Bool { lock.withLock { loading } }

    func close() async {
        lock.withLock { turn += 1; held = false; answer?.cancel() }
        speaker.flush()
        control.stopAll()
    }

    func hear(_ samples: [Float]) {
        let samples = deaf.pass(samples, speaker)
        earQueue.async { [self] in
            recent += samples
            if recent.count > micRate / 2 { recent.removeFirst(recent.count - micRate / 2) }
            let before = talking
            ear.hear(samples)
            // The start needs the half second before it, or the first word is lost.
            if talking || before { transcribe(before ? samples : recent, new: !before) }
        }
    }

    /// Runs when the user makes a sound: silent at once, and no action goes on.
    /// The answer is only held, because this can be an "um" or a cough.
    private func heardSpeech() {
        let hold = lock.withLock { () -> Bool in
            talk += 1
            maybeEcho = speaker.playing(within: Self.echoTail)
            if maybeEcho && echoes { return false }
            held = true
            speaker.hold()
            return true
        }
        if hold { control.stop() }
        mark("heard speech")
        talking = true
    }

    /// The sound had words, so the old answer is over. Runs on textQueue.
    private func interrupt(_ talk: Int) {
        guard wordsIn != talk else { return }
        wordsIn = talk
        lock.withLock {
            turn += 1
            speaker.flush()
            answer?.cancel()
        }
        control.stopAll()
        goOn(talk)
    }

    /// Lets sound and actions through again, unless the user already makes a new sound.
    private func goOn(_ talk: Int) {
        lock.withLock {
            guard self.talk == talk else { return }
            held = false
            speaker.release()
        }
    }

    /// Waits until it is clear what a new sound was, then runs `body` in one step with that check.
    /// Returns false if the turn is over.
    private func whenClear(_ mine: Int, _ body: () -> Void) -> Bool {
        while true {
            let done = lock.withLock { () -> Bool? in
                if turn != mine { return false }
                if held { return nil }
                body()
                return true
            }
            if let done { return done }
            usleep(2_000)
        }
    }

    func devicesChanged() { if deaf.follow(speaker) { goDeaf() } }

    private func goDeaf() {
        onNotice(DeafWhileTalking.notice(settings))
        log("(it doesn't listen while it talks, because this speaker comes back into the microphone)")
        if !DeafWhileTalking.told(speaker) { notice = DeafWhileTalking.notice(settings) }
    }

    private func isEcho(_ text: String) -> Bool { lock.withLock { maybeEcho && Echo.matches(text, said) } }

    /// People say yes to the question on the screen. That must not end it, and it is no answer either.
    private func saysOnlyYes(_ text: String) -> Bool { control.isAsking && isOnlyConsent(text) }

    private func transcribe(_ samples: [Float], new: Bool) {
        let talk = lock.withLock { self.talk }
        textQueue.async { [self] in
            do {
                if new {
                    session = try recognizer.createSession()
                    finals = []
                }
                let parts = try session?.pushAudio(samples) ?? []
                finals += parts.filter(\.isFinal).map(\.text)
                guard parts.contains(where: { !withoutFiller($0.text).isEmpty }) else { return }
                // A part that is not final has all words since the last final one.
                let all = withoutFiller((finals + [parts.last.map { $0.isFinal ? "" : $0.text } ?? ""]).joined(separator: " "))
                if isEcho(all) || saysOnlyYes(all) { goOn(talk) } else { interrupt(talk) }
            } catch { log("Speech to text failed: \(error)") }
        }
    }

    /// Starts on the answer at the first short pause. If the user does not sound finished,
    /// nothing is heard or done until the pause is long enough.
    private func finishTurn(_ done: Bool) {
        talking = false
        let talk = lock.withLock { self.talk }
        let ended = now()
        let holdUntil = done ? ended : ended + Self.unsurePause
        // Async on earQueue first, so the last samples of this call reach textQueue before the end.
        earQueue.async { [self] in textQueue.async { [self] in
            do {
                // The recognizer reads ahead 0.3 seconds, so it needs that much after the last word.
                finals += try session?.pushAudio([Float](repeating: 0, count: micRate * 2 / 5)).filter(\.isFinal).map(\.text) ?? []
                finals += try session?.finalize().map(\.text) ?? []
                session = nil
                var text = withoutFiller(finals.joined(separator: " "))
                mark("text ready")
                guard !text.isEmpty else { return goOn(talk) }
                if isEcho(text) {
                    log("(my own voice)")
                    lock.withLock { echoes = true }
                    return goOn(talk)
                }
                if saysOnlyYes(text) {
                    log("(only a click can answer the question on the screen)")
                    return goOn(talk)
                }
                lock.withLock {
                    overAnswer = maybeEcho && echoes ? overAnswer + 1 : 0
                    if maybeEcho && echoes { text = Echo.removed(from: text, said) }
                    if overAnswer == 3, deaf.start() { goDeaf() }
                }
                guard !text.isEmpty else { return goOn(talk) }
                interrupt(talk)
                lock.withLock {
                    let mine = turn
                    let old = answer
                    let goesOn = !unanswered.isEmpty
                    unanswered = goesOn ? unanswered + " " + text : text
                    let all = unanswered
                    log("You: \(all)")
                    onHeard(all)
                    answer = Task(priority: .userInitiated) {
                        await old?.value
                        if goesOn { self.chat.forgetLastTurn() }
                        await self.speak(all, turn: mine, ended: ended, holdUntil: holdUntil)
                    }
                }
            } catch {
                log("Speech to text failed: \(error)")
                goOn(talk)
            }
        } }
    }

    private func speak(_ text: String, turn mine: Int, ended: Double, holdUntil: Double) async {
        let current = { [self] in lock.withLock { turn == mine } }
        let (pieces, feed) = AsyncStream<String>.makeStream()
        // Speaking runs beside the model, so the first piece plays while the model still writes.
        let speaking = Task(priority: .userInitiated) { [self] in
            var first = true
            for await piece in pieces where current() {
                mark("piece ready")
                // This is not the answer yet, so what the user says next still belongs to the same request.
                let waits = piece == Self.loadingText
                log("Blood Drive: \(piece)")
                lock.withLock { said = speaker.playing(within: 3) ? said + " " + piece : piece }
                try await voice.speak(piece) { sound in
                    pause(until: holdUntil)
                    // The check and the play are one step, so nothing plays after an interruption.
                    let played = whenClear(mine) { if !waits { unanswered = "" }; speaker.play(sound) }
                    if first, played, !waits {
                        first = false
                        mark("first sound")
                        Usage.record("answer", mode: .local, model: settings.llm, session: chat.session,
                                     ["response_ms": Int((now() - ended) * 1000)])
                    }
                    return played
                }
            }
        }
        // Once in a talk, because without the model nobody can tell yet if the user meant Blood Drive.
        let patience = Task { [self] in
            try await Task.sleep(for: .seconds(1))
            if lock.withLock({ turn == mine && loading && !saidLoading }) {
                lock.withLock { saidLoading = true }
                feed.yield(Self.loadingText)
            }
        }
        defer { patience.cancel() }
        var clauses = Clauses()
        do {
            let meant = try await chat.reply(to: text, say: { clauses.add($0).forEach { feed.yield($0) } }, act: { [self] tool, arguments, said in
                pause(until: holdUntil)
                let go = whenClear(mine) { unanswered = "" }
                return go ? runTool(tool, arguments, said: said, control: control, say: { feed.yield($0) }) : "stopped before it ran"
            })
            if let last = clauses.finish() { feed.yield(last) }
            if !meant {
                // They may only have paused in a sentence that is meant for Blood Drive.
                pause(until: holdUntil)
                _ = whenClear(mine) {
                    unanswered = ""
                    chat.forgetLastTurn()
                    log("(not for me)")
                }
            }
        } catch {
            if current() { log("The answer failed: \(error)") }
        }
        // After the answer, so that the answer is not late.
        if current(), let notice = lock.withLock({ () -> String? in defer { notice = nil }; return notice }), deaf.isOn {
            DeafWhileTalking.tell(speaker)
            feed.yield(notice)
        }
        feed.finish()
        do { try await speaking.value } catch { log("The voice failed: \(error)") }
    }
}

private func pause(until time: Double) {
    let left = time - now()
    if left > 0 { usleep(UInt32(left * 1_000_000)) }
}
