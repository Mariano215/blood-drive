import AudioCommon
import Foundation
import ParakeetStreamingASR
import SpeechVAD

extension ParakeetStreamingASRModel {
    /// A session for one stretch of talk. The library also looks for the end of a sentence by itself, after 1.3 seconds of
    /// silence, and loses the whole text if that falls into the last piece of sound. The `Ear` finds the end here, so it is off.
    func newSession() throws -> StreamingSession {
        let session = try createSession()
        session.eouDebounceMs = .max
        return session
    }
}

/// The text of one stretch of talk while it comes in.
private final class Writing {
    private let session: StreamingSession
    private var finals: [String] = []
    init(_ recognizer: ParakeetStreamingASRModel) throws { session = try recognizer.newSession() }

    /// All words so far, or nil if this sound brought no text.
    func add(_ samples: [Float]) throws -> String? {
        let parts = try session.pushAudio(samples)
        finals += parts.filter(\.isFinal).map(\.text)
        guard parts.contains(where: { !withoutFiller($0.text).isEmpty }) else { return nil }
        // A part that is not final has all words since the last final one.
        return withoutFiller((finals + [parts.last.map { $0.isFinal ? "" : $0.text } ?? ""]).joined(separator: " "))
    }

    func finish() throws -> String {
        // The recognizer reads ahead 0.3 seconds, so it needs that much after the last word.
        _ = try add([Float](repeating: 0, count: micRate * 2 / 5))
        finals += try session.finalize().map(\.text)
        return withoutFiller(finals.joined(separator: " "))
    }
}

/// The sound of the last seconds, and where the stretches of talk in it begin and end. A short first word, such as "Quit",
/// can be a stretch of its own that is too short to become text. Then the next stretch gets its sound too.
struct Stretches {
    /// Longer than the pause after a first word, and shorter than the time between two requests.
    static let gap = micRate * 3 / 2
    /// The most that is taken from the stretch before.
    static let most = micRate
    private static let lead = micRate / 2
    private var recent: [Float] = []
    private var count = 0
    private var began = 0
    private var ended: Int?

    mutating func add(_ samples: [Float]) {
        recent += samples
        count += samples.count
        let keep = Self.most + Self.gap + micRate / 2
        if recent.count > keep { recent.removeFirst(recent.count - keep) }
    }

    /// The sound of a stretch that begins now, with the half second before it, or its first word is lost. `longer` has the
    /// stretch before it too. It is nil if that is too long ago, or if `playing` says that the speaker was on since then.
    mutating func start(playing: (_ within: Double) -> Bool) -> (sound: [Float], longer: [Float]?) {
        var longer: [Float]?
        if let ended, count - ended <= Self.gap {
            let length = min(count - max(began, ended - Self.most), recent.count)
            if !playing(Double(length) / Double(micRate)) { longer = Array(recent.suffix(length)) }
        }
        began = max(0, count - Self.lead)
        return (Array(recent.suffix(Self.lead)), longer)
    }

    mutating func end() { ended = count }

    /// `longer` is the text with the stretch before. It counts only if it has the same text with more words in front.
    /// A cough in front of a request can change its words, and then the text without the cough is the right one.
    static func best(_ text: String, longer: String?) -> String {
        guard let longer else { return text }
        let (short, long) = (text.filter { $0 != " " }, longer.filter { $0 != " " })
        return long.count > short.count && long.hasSuffix(short) ? longer : text
    }
}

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
    private var stretches = Stretches()
    /// This stretch began while the user held the talk key over a question, so it can only be the answer to it.
    private var isAnswer = false
    /// This stretch began while the user held the talk key, so it is for the Mac and not for a person in the room.
    private var withKey = false
    // Used on textQueue only.
    private var writing: Writing?
    /// Writes the same stretch with the sound of the one before it.
    private var longer: Writing?
    /// The last stretch of talk that had words in it.
    private var wordsIn = 0
    /// The stretch before had no words, so the next one gets its sound too. That happens once, or a noise could go on for ever.
    private var wordless = false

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
    /// The microphone is off for good, so nobody waits for the rest of a sentence.
    private var finishing = false
    private var hearing = false
    private var keyIsDown = false
    /// A press of the talk key began this talk. Set before `start`.
    var keyStarted = false
    /// The microphone went on again only for the answer to a question.
    private var onlyAnswers = false
    /// Turns that are still turned into text or answered.
    private var working = 0
    private var closed = false
    /// This talk goes on with the conversation of another one, and nobody said anything in it yet.
    private var goesOnWithOther: Bool
    static let loadingText = "One moment, I'm still loading."
    /// How long after the end the last echo can begin, with the time that the detector needs.
    private static let echoTail = 0.5

    /// `before` is a talk that ended just now. This one goes on with its conversation.
    init(_ settings: Settings, speaker: Speaker, control: Control, after before: LocalEngine? = nil) {
        self.settings = settings
        self.speaker = speaker
        self.control = control
        chat = before?.chat ?? Chat(model: settings.llm, mode: .local, meter: Meter(path: Settings.socket))
        goesOnWithOther = before != nil
        // Its last answer can still run for a moment, and the first one here waits for that.
        answer = before?.lock.withLock { before?.answer }
        control.session = chat.session
        chat.understands = { [weak control] in control?.understands($0, before: $1) ?? false }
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
    var isBusy: Bool { lock.withLock { hearing || working > 0 } || control.isAsking }

    func finishHearing() {
        lock.withLock { finishing = true }
        // A second of the silence after the last word, all at once, so that its end is found as in any talk.
        for _ in 0..<50 { listen([Float](repeating: 0, count: micRate / 50)) }
    }

    /// The talk key went down or up. What the user says while they hold it can answer a question on the screen.
    func holdKey(_ down: Bool) { lock.withLock { keyIsDown = down } }

    /// The microphone of a talk that was over goes on again, for the answer to a question and nothing else.
    func hearAnswer() { lock.withLock { finishing = false; onlyAnswers = true } }

    /// Forgets the conversation that this talk went on with.
    func startFresh() { chat.forgetAll() }

    func close() async {
        lock.withLock { closed = true; turn += 1; held = false; answer?.cancel() }
        speaker.flush()
        control.stopAll()
    }

    func hear(_ samples: [Float]) {
        guard !lock.withLock({ finishing || closed }) else { return }
        listen(deaf.pass(samples, speaker))
    }

    private func listen(_ samples: [Float]) {
        earQueue.async { [self] in
            stretches.add(samples)
            let before = talking
            ear.hear(samples)
            if before {
                if !talking { stretches.end() }
                transcribe(samples)
            } else if talking {
                // Never sound from before or during an answer, because that can be the echo.
                let (sound, longer) = stretches.start { speaker.playing(within: $0 + Self.echoTail) }
                transcribe(sound, longer: longer, new: true)
            }
        }
    }

    /// Runs when the user makes a sound: silent at once, and no action goes on.
    /// The answer is only held, because this can be an "um" or a cough.
    private func heardSpeech() {
        let asks = control.isAsking
        (isAnswer, withKey) = lock.withLock { (keyIsDown && (asks || onlyAnswers), keyIsDown) }
        let hold = lock.withLock { () -> Bool in
            talk += 1
            hearing = true
            maybeEcho = speaker.playing(within: Self.echoTail)
            if maybeEcho && echoes { return false }
            held = true
            speaker.hold()
            return true
        }
        if hold, !isAnswer { control.stop() }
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

    private func transcribe(_ samples: [Float], longer: [Float]? = nil, new: Bool = false) {
        let talk = lock.withLock { self.talk }, isAnswer = isAnswer
        textQueue.async { [self] in
            do {
                if new {
                    writing = try Writing(recognizer)
                    self.longer = nil
                    if wordless, longer != nil { self.longer = try Writing(recognizer) }
                    wordless = false
                }
                _ = try self.longer?.add(new ? longer! : samples)
                guard let all = try writing?.add(samples) else { return }
                if isAnswer || isEcho(all) || saysOnlyYes(all) { goOn(talk) } else { interrupt(talk) }
            } catch { log("Speech to text failed: \(error)") }
        }
    }

    /// Starts on the answer at the first short pause. If the user does not sound finished,
    /// nothing is heard or done until the pause is long enough.
    private func finishTurn(_ done: Bool) {
        talking = false
        let (talk, last) = lock.withLock { hearing = false; working += 1; return (self.talk, finishing) }
        let ended = now()
        let holdUntil = done || last ? ended : ended + Self.unsurePause
        // Async on earQueue first, so the last samples of this call reach textQueue before the end.
        let isAnswer = isAnswer, withKey = withKey
        earQueue.async { [self] in textQueue.async { [self] in
            defer { lock.withLock { working -= 1 } }
            do {
                var text = Stretches.best(try writing?.finish() ?? "", longer: try longer?.finish())
                let joined = longer != nil
                (writing, longer) = (nil, nil)
                mark("text ready")
                guard !text.isEmpty else {
                    wordless = !joined
                    return goOn(talk)
                }
                if isEcho(text) {
                    DebugLog.write("own voice", ["text": text])
                    log("(my own voice)")
                    lock.withLock { echoes = true }
                    return goOn(talk)
                }
                if isAnswer {
                    DebugLog.write("answer to a question", ["text": text])
                    if let yes = spokenAnswer(text), control.isAsking {
                        log("You, to the question: \(yes ? "yes" : "no")")
                        control.answer(yes)
                    } else {
                        // The question stays, so the user sees that this was no answer.
                        log("(no answer to the question: \(text))")
                    }
                    onHeard(text)
                    return goOn(talk)
                }
                if saysOnlyYes(text) {
                    log("(to answer the question on the screen, click there, or hold the talk key)")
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
                    // The talk ended while this became text. Nothing of it may start any more.
                    guard !closed else { return }
                    let mine = turn, first = goesOnWithOther
                    goesOnWithOther = false
                    let old = answer
                    let goesOn = !unanswered.isEmpty
                    unanswered = goesOn ? unanswered + " " + text : text
                    let all = unanswered
                    log("You: \(all)")
                    DebugLog.heard(all, ended: ended)
                    onHeard(all)
                    working += 1
                    answer = Task(priority: .userInitiated) {
                        defer { self.lock.withLock { self.working -= 1 } }
                        await old?.value
                        if first { self.chat.forgetUndone() }
                        if goesOn { self.chat.forgetLastTurn() }
                        await self.speak(all, loose: withKey || self.keyStarted && beginsAsCommand(all), turn: mine, ended: ended, holdUntil: holdUntil)
                    }
                }
            } catch {
                log("Speech to text failed: \(error)")
                goOn(talk)
            }
        } }
    }

    private func speak(_ text: String, loose: Bool, turn mine: Int, ended: Double, holdUntil: Double) async {
        let current = { [self] in lock.withLock { turn == mine } }
        let (pieces, feed) = AsyncStream<String>.makeStream()
        // Speaking runs beside the model, so the first piece plays while the model still writes.
        let speaking = Task(priority: .userInitiated) { [self] in
            var first = true
            for await piece in pieces where current() {
                mark("piece ready")
                // This is not the answer yet, so what the user says next still belongs to the same request.
                let waits = piece == Self.loadingText
                if piece == quietly {
                    pause(until: holdUntil)
                    if whenClear(mine, { unanswered = ""; if settings.micSounds { speaker.play(Chime.done) } }) { log("(done)") }
                    continue
                }
                log("Blood Drive: \(piece)")
                DebugLog.write("spoken", ["text": piece, "after_ms": Int((now() - ended) * 1000)])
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
            let meant = try await chat.reply(to: text, loose: loose, say: { clauses.add($0).forEach { feed.yield($0) } }, act: { [self] tool, arguments, said in
                pause(until: holdUntil)
                let go = whenClear(mine) { unanswered = "" }
                DebugLog.write("action", ["tool": tool, "said": said, "after_ms": Int((now() - ended) * 1000), "ran": go])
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
                    DebugLog.write("skipped", [:])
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
