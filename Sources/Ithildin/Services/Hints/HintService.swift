import AVFoundation
import Foundation
import HintCore
import NotchCore
import PixelCore
import Synchronization

/// Listens for questions and writes short answers. What it decides is in `HintMachine`, `GateQueue` and `CardDeck`; here is
/// what they need: ears, the speech helper, the notes and Claude Code.
@MainActor
final class HintService: HintProviding {
    /// A question on its way to its card.
    private final class Job {
        var question: GateQuestion
        /// The owner has said it.
        let isOwn: Bool
        /// He has asked it here, by voice or by typing, and waits for it. Not one of the meeting.
        let isAsked: Bool
        let asked: Date
        /// When its last word was said, by the clock of the sound.
        let end: Double
        /// The recording it was asked in.
        let recording: (folder: URL, since: Date)?
        var body = CardBody(), status: CardStatus
        /// Its card has a turn. That of a direct answer comes up with its first words, not before.
        var isComing = false
        var isShown = false, hasWords = false, isFinished = false
        var work: [Task<Void, Never>] = []
        /// The question before somebody explained it, and when the explanation ended.
        var replaced: (question: GateQuestion, end: Double)?

        init(_ question: GateQuestion, isOwn: Bool, isAsked: Bool, asked: Date, end: Double, recording: (folder: URL, since: Date)?, status: CardStatus) {
            (self.question, self.isOwn, self.isAsked, self.asked) = (question, isOwn, isAsked, asked)
            (self.end, self.recording, self.status) = (end, recording, status)
        }
    }

    /// A question that is told apart and answered in one go.
    private final class DirectTurn {
        /// What was asked, and the question it is the answer to. Nil until that is over.
        let heard: GateRequest
        var request: GateRequest?
        let sent: Double, isEarly: Bool
        var head: DirectParser.Head?, body: CardBody?, answer: ClaudeAnswer?
        var isTold = false, isOver = false
        var card: (id: Int, job: Job)?
        /// Has not come through the gate.
        var explanation: Clarity.Due?

        init(_ heard: GateRequest, sent: Double, isEarly: Bool) {
            (self.heard, self.sent, self.isEarly) = (heard, sent, isEarly)
            request = isEarly ? nil : heard
        }
    }

    /// Shut at once, however long the microphone takes to close: the sound of two sources must not meet in one stream.
    private final class Gate: Sendable {
        private let state = Atomic(0)
        /// Which opening this is, 0 while it is shut.
        var opening: Int {
            get { state.load(ordering: .acquiring) }
            set { state.store(newValue, ordering: .releasing) }
        }
    }

    private struct Shown: Equatable {
        var hints: HintState, cards: [HintCard], projects: [HintProject], indexedFiles: Int?
    }

    let isReady = true
    var onChange: () -> Void = {}
    /// What goes on, for the replay. The texts of a meeting go nowhere else.
    var journal: ((_ event: String, _ fields: [String: Any]) -> Void)?

    /// The settings of the owner. They have to be passed on whenever they change.
    var settings: Settings { didSet { settingsChanged(from: oldValue) } }

    private let world: HintWorld
    private let recorder: any HintRecording
    private var machine = HintMachine(), joiner = UtteranceJoiner(), gate = GateQueue(), deck: CardDeck
    private lazy var speech: any HintSpeech = makeSpeech()
    private lazy var pool = makePool()
    private lazy var indexer = HintIndexer { [weak self] count in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.counted(count) } }
    }
    private lazy var callEar = world.call(sink()) { [weak self] event in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.callEar(event) } }
    }
    private lazy var microphone = world.microphone(sink()) { [weak self] event in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.microphone(event) } }
    }
    private lazy var room = world.room(roomSink()) { [weak self, roomGate] event in
        let opening = roomGate.opening
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.room(event, of: opening) } }
    }
    private let loudest = Loudest(), roomGate = Gate()
    /// By the clock of the sound. What was said before is not for the hints.
    private var roomSince = 0.0
    private var roomOpenings = 0, usesHeadphones = false
    /// A dictation is noticed this late at worst, see `RecorderService.hintsWantMicrophone`.
    private static let lateNotice = 2.5
    private nonisolated static let longestMap = 6000
    /// In a minute, and how many may be asked too early for one question.
    private static let mostDirect = 30, mostWasted = 2, mostExplained = 10
    /// How long an explanation waits for somebody to read it.
    private static let mostPatience = 5.0

    private var inputs: [HintMachine.Input] = [], isTaking = false
    private var listening = HintMachine.Listening.nothing
    /// Opening and closing one after the other.
    private var callSteps: Task<Void, Never>?, microphoneSteps: Task<Void, Never>?
    /// When the speech helper goes, if nobody asks anything.
    private var speechEnds: Date?
    /// Until the helper is ready again, whatever is told about its model meanwhile.
    private var isSpeechBroken = false
    private var speechTrouble: HintTrouble?, callTrouble: HintTrouble?, microphoneTrouble: HintTrouble?
    /// What was begun before the mode was switched off is not for the next time.
    private var run = 0
    private var jobs: [Int: Job] = [:]
    private var clarity = Clarity()
    /// Questions of the talk that may still be explained, better answers that take the place of old ones once they are whole,
    /// and cards whose explanation is being read.
    private var explainable: [Int: Job] = [:], updates: [Int: Job] = [:], explaining: Set<Int> = []
    /// When the last ones were asked in one go.
    private var directAt: [Double] = [], explainedAt: [Double] = []
    /// Asked before its question was over, and how many were for nothing in this utterance. `end`: of the last one.
    private var early: DirectTurn?, wasted = (end: 0.0, count: 0)
    private var lastQuestion: (text: String, at: Date)?
    private var earlier: [AnswerRequest.Earlier] = []
    /// A work meeting is on, and what is said in it may be worth a card without a question.
    private var followsTalk = false
    /// Closed at the end of a question by voice, while it still counts as listened to.
    private var isMicrophoneFlushed = false
    private var topics = TopicWatch()
    /// `talk`: the one it was asked in. `questions`: how many there have been, a topic never comes after one.
    private var topicWork: Task<Void, Never>?, talk = 0, questions = 0
    private var folders: Task<Void, Never>?, foldersNumber = 0
    /// `mapped`: the folders `map` and `topNotes` are about.
    private var map = "", topNotes = "", mapped: HintIndexer.Plan?, mapNumber = 0
    /// What the notes are read from. Nil while that is not known.
    private var plan: HintIndexer.Plan?
    /// Their page has been open. Until then, and with the mode off, nobody looks into the projects.
    private var showsProjects = false
    private var file: (folder: URL, hints: HintsFile)?
    private let writing = DispatchQueue(label: "ithildin.hints.file", qos: .utility)
    private var timer: Timer?, shown: Shown?
    private var knownProjects: [HintProject] = []
    private(set) var indexedFiles: Int?

    init(world: HintWorld, recorder: any HintRecording, settings: Settings) {
        (self.world, self.recorder, self.settings) = (world, recorder, settings)
        deck = CardDeck(life: settings.hints.lifeSeconds)
    }

    /// Seconds of the sound, as in the journal, and how many could not be listened to in time.
    var clock: Double { speech.feed.now }
    var lostSound: Double { speech.feed.dropped }

    /// Until the mode is switched on for the first time there is neither a speech helper nor Claude Code.
    private var hasBegun: Bool { run > 0 }
    private var isEnabled: Bool { settings.enabledParts.contains(.hint) }

    // MARK: - For the notch

    var hints: HintState { machine.state(trouble: machine.isOn ? trouble : nil, isBusy: deck.isBusy || !updates.isEmpty || !explaining.isEmpty || jobs.values.contains { !$0.isFinished }) }
    var cards: [HintCard] { deck.cards }

    var states: [StateID: Date] {
        if let since = machine.hearingSince { return [.hear: since] }
        return machine.onSince.map { [.hint: $0] } ?? [:]
    }

    var projects: [HintProject] { knownProjects }

    func lookForProjects() {
        showsProjects = true
        if isEnabled { readFolders() }
    }

    func voices() -> Voices { Voices(me: machine.hearingSince == nil && !machine.hearsRoom ? nil : loudest.take()) }

    func setOn(_ isOn: Bool) { if isEnabled || !isOn { take(.setOn(isOn)) } }

    func toggleMicrophone() {
        if !isEnabled { return }
        microphoneTrouble = nil
        take(.microphone)
    }

    func ask(_ text: String) { if isEnabled { take(.typed(text)) } }
    func hearOwner(_ isWanted: Bool) { take(.hearOwner(isWanted)) }

    func close(_ id: Int) {
        // Without its card a question that has no answer yet needs none.
        if let job = jobs[id], !job.isFinished { drop(id) }
        dropUpdate(id, "closed")
        deck.close(id, now: world.now())
        update()
    }

    func pin(_ id: Int, _ isOn: Bool) {
        deck.pin(id, isOn, now: world.now())
        update()
    }

    func hover(_ id: Int, _ isOver: Bool) {
        deck.hover(id, isOver, now: world.now())
        update()
    }

    // MARK: - From the other services

    /// A call or a recording has begun or ended, or another program uses the microphone now or does not any more.
    func recorderChanged() {
        let isRecorded = recorder.running != nil
        take(.callMicrophone(isOpen: recorder.callUsesMicrophone))
        take(.meeting(isOn: isRecorded || recorder.call != nil, isRecorded: isRecorded))
        take(.others(useMicrophone: othersUseMicrophone))
    }

    /// Also when a call may be about to begin.
    private var othersUseMicrophone: Bool? { recorder.isOnCall ? true : recorder.othersUseMicrophone }

    /// The recorder is about to open the sound of the Mac itself. Two at once would disturb each other.
    func beforeRecording() async {
        recorderChanged()
        let steps = [callSteps, microphoneSteps].compactMap(\.self)
        if steps.isEmpty { return }
        // The recording begins in any case.
        if await !SystemTrack.wait(atMost: 1, for: { for step in steps { await step.value } }) {
            NSLog("Ithildin does not wait any longer for the hints to stop listening")
        }
    }

    /// Another program needs the Mac now, or does not any more.
    func transcribingChanged() { if hasBegun { speech.refresh() } }

    /// The owner has answered the question of the system.
    func accessChanged() {
        microphoneTrouble = nil
        take(.microphoneBack)
        if callTrouble != nil {
            callTrouble = nil
            if listening.others == .own { hear(others: true) }
        }
        update()
    }

    /// The app quits. After the recorder: a recording is worth more.
    func stop() {
        // Without the moment the processes usually have to leave.
        if hasBegun {
            pool.stop(atOnce: true)
            speech.stopNow()
        }
        take(.setOn(false))
        timer?.invalidate()
        timer = nil
        // A disk that hangs must not keep the app.
        let isWritten = DispatchSemaphore(value: 0)
        writing.async(qos: .userInitiated, flags: .enforceQoS) { isWritten.signal() }
        _ = isWritten.wait(timeout: .now() + 0.5)
    }

    private func settingsChanged(from old: Settings) {
        let new = settings
        if new == old { return }
        deck.life = new.hints.lifeSeconds
        if new.hints.mode != old.hints.mode { take(.followsTalk(wantsTalk)) }
        if !isEnabled {
            take(.setOn(false))
            deck = CardDeck(life: new.hints.lifeSeconds)
            return update()
        }
        func places(_ settings: Settings) -> [AnyHashable] {
            let hints = settings.hints
            return [hints.mainFolder, hints.knowsProjects, hints.excludedProjects, hints.includedProjects, hints.folders, settings.recordingsFolder]
        }
        if machine.isOn || showsProjects, places(new) != places(old) || !old.enabledParts.contains(.hint) { readFolders() }
        update()
    }

    // MARK: - On and off

    private var wantsTalk: Bool { world.followsTopics && settings.hints.mode == .work }

    /// The process for the topics comes and goes with the meeting.
    private func followTalk() {
        let follows = machine.isOn && machine.isInMeeting && wantsTalk
        // What the cards have said stays known as long as the meeting goes on.
        if !machine.isInMeeting || !machine.isOn { topics = TopicWatch() }
        if follows == followsTalk { return }
        followsTalk = follows
        talk += 1
        topicWork = nil
        pool.setTopics(follows)
    }

    private func take(_ input: HintMachine.Input) {
        inputs.append(input)
        // An effect may bring the next one at once.
        if isTaking { return }
        isTaking = true
        // What was known when the hints were on the last time is old.
        if !machine.isOn { inputs.insert(.others(useMicrophone: othersUseMicrophone), at: 0) }
        while !inputs.isEmpty {
            let wasHearing = machine.hearingSince != nil
            let effects = machine.take(inputs.removeFirst(), now: world.now())
            // From now on what he says is his question.
            if !wasHearing && machine.hearingSince != nil { endUtterance(.me) }
            effects.forEach(perform)
        }
        isTaking = false
        recorder.hintsWantMicrophone = machine.wantsRoom || machine.wantsOwner
        followTalk()
        update()
    }

    private func perform(_ effect: HintMachine.Effect) {
        switch effect {
        case .start: begin()
        case .stop: end()
        case .listen(let listening): listen(listening)
        case .flush: flush()
        case .forgetTheLast: forgetTheLast()
        case .useHeadphones:
            usesHeadphones = true
            openRoom()
        case .ask(let text):
            let previous = lastQuestion.flatMap { world.now().timeIntervalSince($0.at) <= 180 ? $0.text : nil } ?? ""
            gate.remember(text, now: speech.feed.now)
            open(GateQuestion(asked: text, mode: settings.hints.mode, previous: previous), isOwn: true, isAsked: true, end: speech.feed.now)
        }
    }

    private func begin() {
        run += 1
        // Nobody has looked for calls until now, or one is just beginning: whether this is a meeting is not known yet.
        if !recorder.isListening || recorder.isOnCall { inputs.append(.unsure) }
        recorder.watchesForHints = true
        inputs += [.others(useMicrophone: othersUseMicrophone), .callMicrophone(isOpen: recorder.callUsesMicrophone), .followsTalk(wantsTalk)]
        pool.stop()
        pool.start(world.claude())
        readFolders()
    }

    private func end() {
        run += 1
        pool.stop()
        indexer.stop()
        plan = nil
        speech.stop()
        Array(jobs.keys).forEach(drop)
        updates.values.forEach { $0.work.forEach { $0.cancel() } }
        (clarity, explainable, updates, explaining) = (Clarity(), [:], [:], [])
        deck.dropUnfinished()
        (joiner, gate, earlier, directAt, explainedAt, lastQuestion, speechEnds) = (UtteranceJoiner(), GateQueue(), [], [], [], nil, nil)
        (early, wasted, usesHeadphones) = (nil, (0, 0), false)
        (speechTrouble, callTrouble, microphoneTrouble, isSpeechBroken) = (nil, nil, nil, false)
        recorder.watchesForHints = false
    }

    private func makePool() -> ClaudePool {
        let pool = ClaudePool(limits: world.limits, now: world.now) { [weak self] in self?.poolChanged() }
        pool.onUsage = { [weak self] role, result in
            self?.journal?("usage", ["role": role.rawValue, "input": result.inputTokens ?? 0, "cached": result.cachedTokens, "output": result.outputTokens])
        }
        return pool
    }

    private func poolChanged() {
        if pool.isWarm { for (id, job) in jobs where job.status == .waiting(.starting) { set(id, job, .waiting(.thinking)) } }
        take(.warm(pool.isWarm))
    }

    private var trouble: HintTrouble? {
        if let trouble = pool.trouble, trouble != .silent { return trouble }
        return microphoneTrouble ?? callTrouble ?? speechTrouble ?? pool.trouble
    }

    // MARK: - Listening

    private func sink() -> SoundTap.Listener {
        { [feed = speech.feed, loudest] voice, buffer in
            if voice == .me { loudest.add(buffer) }
            feed.offer(voice, buffer)
        }
    }

    private func roomSink() -> SoundTap.Listener {
        { [feed = speech.feed, loudest, roomGate] _, buffer in
            if roomGate.opening == 0 { return }
            loudest.add(buffer)
            feed.offer(.them, buffer)
        }
    }

    private func listen(_ new: HintMachine.Listening) {
        let old = listening
        listening = new
        if new != .nothing {
            speechEnds = nil
            speech.start()
        }
        if new.others != old.others {
            if old.others == .own { hear(others: false) }
            // Before anything else opens.
            if old.others == .room { closeRoom() } else if old.others != nil { speech.reset(.them) }
            if old.others == .room && new.others == nil {
                // Switched off, or the owner talks to another program: the beginning of that is not for the hints either.
                _ = joiner.flush(.them)
                dropEarly("not for the hints")
            } else {
                endUtterance(.them)
            }
            if new.others == .own { hear(others: true) } else { callTrouble = nil }
            // In a meeting nobody misses it.
            if new.others == .own || new.others == .recording, old.others == nil || old.others == .room { microphoneTrouble = nil }
        }
        if new.me != old.me {
            endUtterance(.me, from: old.me)
        }
        // Both are the same microphone, and it stays open, unless the end of a question has closed it.
        if new.me != old.me, !(isOurs(old.me) && isOurs(new.me)) || isMicrophoneFlushed {
            isMicrophoneFlushed = false
            if isOurs(old.me) { inOrder(&microphoneSteps) { await $0.microphone.stop() } }
            if old.me != nil { inOrder(&microphoneSteps) { $0.speech.reset(.me) } }
            if isOurs(new.me) { inOrder(&microphoneSteps) { if $0.isOurs($0.listening.me) { $0.microphone.start() } } }
        }
        if new.others == .room && old.others != .room { openRoom() }
        if [new.others, new.me].contains(.recording) { recorder.tap.connect(sink()) } else { recorder.tap.disconnect() }
        if new == .nothing {
            // Another question may follow soon, and loading the model again would take its time.
            if isOurs(old.me) || old.others == .room, machine.isOn { speechEnds = world.now().addingTimeInterval(world.speechLife) } else { speech.stop() }
        }
    }

    /// Of the two sources that are our own microphone in a meeting.
    private func isOurs(_ source: HintMachine.Source?) -> Bool { source == .own || source == .aside }

    /// After the sound of the call has gone.
    private func openRoom() {
        let before = callSteps
        roomOpenings += 1
        let opening = roomOpenings
        inOrder(&microphoneSteps) { service in
            await before?.value
            // It was closed meanwhile, and perhaps is to be opened anew after that.
            if opening != service.roomOpenings { return }
            service.roomSince = service.speech.feed.now
            service.roomGate.opening = opening
            service.room.start(withHeadphones: service.usesHeadphones)
        }
    }

    private func closeRoom() {
        roomGate.opening = 0
        roomOpenings += 1
        inOrder(&microphoneSteps) { service in
            await service.room.stop()
            service.speech.reset(.them)
        }
    }

    /// Of what the room has asked in the last moments nothing comes any more. A card that is there already stays.
    private func forgetTheLast() {
        let since = max(speech.feed.now - Self.lateNotice, roomSince)
        gate.forget(since: since)
        lastQuestion = nil
        for (id, job) in jobs where !job.isOwn && !job.isAsked && !job.isShown && job.end >= since {
            journal?("dropped", ["card": id, "why": "not for the hints"])
            drop(id)
            clarity.forget(card: id)
        }
        clarity.forgetOthers(since: since)
        explaining = explaining.filter { clarity.knows(card: $0) }
        for (id, job) in updates where !job.isOwn && job.replaced.map({ $0.end >= since }) == true { dropUpdate(id, "not for the hints") }
        // The question itself was asked before that, and its answer has been given up for this one.
        for (id, job) in jobs where !job.isOwn && !job.hasWords && !job.isFinished {
            guard let old = job.replaced, old.end >= since else { continue }
            journal?("kept", ["card": id, "why": "not for the hints"])
            answerAnew(id, takeOver(id, job, old.question))
        }
    }

    private func hear(others isOn: Bool) {
        // It may still be listening to the room.
        let before = microphoneSteps
        inOrder(&callSteps) { service in
            if !isOn { return await service.callEar.stop() }
            // A recording that has just ended may still hold the sound of the Mac. Its files may take much longer than that.
            let closed = Task { await service.recorder.soundClosed() }
            _ = await SystemTrack.wait(atMost: 5) { await closed.value }
            await before?.value
            if service.listening.others == .own { service.callEar.start() }
        }
    }

    /// The last words of his question. Sound that comes after a flush would belong to the next phrase.
    private func flush() {
        if listening.me != .own { return speech.flush(.me) }
        isMicrophoneFlushed = true
        inOrder(&microphoneSteps) { await $0.microphone.stop() }
        inOrder(&microphoneSteps) { $0.speech.flush(.me) }
    }

    private func inOrder(_ steps: inout Task<Void, Never>?, _ step: @escaping @MainActor (HintService) async -> Void) {
        let last = steps
        steps = Task {
            await last?.value
            await step(self)
        }
    }

    private func callEar(_ event: HintEarEvent) {
        if case .failed(let why) = event { NSLog("Ithildin does not hear the call for the hints: %@", why) }
        guard listening.others == .own else { return }
        callTrouble = switch event {
        case .on, .silent: nil
        case .notAllowed: .needsCallAudio
        case .failed: .callIsLost
        case .endedByOwner: .callEndedByOwner
        }
        update()
    }

    private func microphone(_ event: HintEarEvent) {
        if case .failed(let why) = event { NSLog("Ithildin cannot open the microphone for a question: %@", why) }
        guard isOurs(listening.me) else { return }
        // Without his words the topics are only a little harder to understand, so only what he can mend is said.
        let isMissed = machine.hearingSince != nil || event == .notAllowed
        microphoneTrouble = event == .on || !isMissed ? nil : .needsMicrophone
        if event == .on { update() } else { take(.deaf) }
    }

    /// `opening`: what an earlier one tells late says nothing about this one.
    private func room(_ event: HintEarEvent, of opening: Int) {
        if case .failed(let why) = event { NSLog("Ithildin cannot listen outside a meeting: %@", why) }
        guard opening != 0, opening == roomGate.opening else { return }
        microphoneTrouble = nil
        switch event {
        case .on: take(.room(nil))
        case .silent(let why): take(.room(why))
        case .notAllowed, .failed, .endedByOwner:
            microphoneTrouble = .needsMicrophone
            take(.deaf)
        }
    }

    // MARK: - What is heard

    /// What comes from the helper late: nobody listens to that side any more, or it was said before the room was listened to.
    private func isOver(_ voice: Voice, _ end: Double) -> Bool {
        voice == .them && (listening.others == nil || listening.others == .room && end < roomSince)
    }

    private func makeSpeech() -> any HintSpeech {
        let speech = world.speech { [weak self, recorder] in
            do {
                let launch = try await recorder.liveSpeech { percent in self?.speechFailed(.noSpeechModel(percent: percent)) }
                self?.speechFailed(nil)
                return launch
            } catch {
                if error is SpeechProblem { self?.speechFailed(.noSpeechModel(percent: nil)) }
                throw error
            }
        }
        speech.onEvent = { [weak self] in self?.heard($0) }
        return speech
    }

    private func speechFailed(_ trouble: HintTrouble?) {
        guard machine.isOn else { return }
        speechTrouble = trouble ?? (isSpeechBroken ? .speechIsBroken : nil)
        update()
    }

    private func heard(_ event: LiveSpeech.Event) {
        guard machine.isOn else { return }
        let isAsking = machine.hearingSince != nil
        switch event {
        case .mark(let mark):
            journal?("mark", ["what": mark.kind.rawValue, "end": mark.at, "heard": mark.heard, "text": mark.text, "ms": milliseconds(since: mark.at)])
            if mark.kind == .dropped { dropEarly("dropped") }
            return
        case .draft(let phrase): return isOver(phrase.voice, phrase.end) ? () : foresee(phrase)
        case .speech(let voice, let at) where isOver(voice, at), .asked(let voice, let at) where isOver(voice, at): return
        case .phrase(let phrase) where isOver(phrase.voice, phrase.end): return
        case .lostQuickEar(let why):
            NSLog("Ithildin goes on without TinyASR: %@", why)
            journal?("error", ["what": "tinyasr", "text": why])
            return
        case .ready: (speechTrouble, isSpeechBroken) = (nil, false)
        case .failed(let why):
            NSLog("Ithildin cannot listen for the hints: %@", why)
            journal?("error", ["what": "speech", "text": why])
            // Without the model there was nothing that could break.
            if case .noSpeechModel = speechTrouble { speechTrouble = .noSpeechModel(percent: nil) } else { (speechTrouble, isSpeechBroken) = (.speechIsBroken, true) }
        case .speech(.me, _) where isAsking: return take(.speech)
        case .quiet(.me) where isAsking: return take(.quiet)
        case .phrase(let phrase) where phrase.voice == .me && isAsking:
            log(phrase)
            return take(.phrase(phrase.text))
        // The end of his question by voice, without a recording: it has been asked already.
        case .speech(.me, _) where !followsOwner: return
        case .phrase(let phrase) where phrase.voice == .me && !followsOwner: return
        case .speech(let voice, let start): joiner.speechBegan(voice, at: start)
        case .quiet(let voice): joiner.quiet(voice)
        case .phrase(let phrase):
            log(phrase)
            gate.hear(phrase)
            topics.hear(phrase)
            clarity.hear(phrase)
            joiner.add(phrase)
        case .asked(let voice, let at):
            var isNew = joiner.asked(voice, at: at)
            if !isNew && gate.asked(at: at, now: speech.feed.now) {
                isNew = true
                clarity.asked(at: at)
            }
            journal?("asked", ["end": at, "new": isNew])
        }
        goOn()
    }

    private var followsOwner: Bool { listening.me == .recording || listening.me == .aside }

    private func log(_ phrase: HeardPhrase) {
        journal?("phrase", [
            "who": name(phrase.voice), "start": phrase.start, "end": phrase.end, "text": phrase.text, "ms": milliseconds(since: phrase.end)
        ].merging(phrase.asked.map { ["asked": $0] } ?? [:]) { $1 })
    }

    private func name(_ voice: Voice) -> String { voice == .me ? "me" : "others" }
    private func milliseconds(since end: Double) -> Int { Self.milliseconds(speech.feed.now - end) }
    /// 0 for what is no time at all.
    static func milliseconds(_ seconds: Double) -> Int { Int(exactly: (seconds * 1000).rounded(.towardZero)) ?? 0 }

    /// Whatever this side was saying is over: its sound comes from somewhere else now.
    private func endUtterance(_ voice: Voice, from source: HintMachine.Source? = nil) {
        if let said = joiner.flush(voice) { add(said, isAside: source == .aside || source == nil && listening.me == .aside) }
    }

    /// `isAside`: when the owner has said it in a call without a recording. There he asks with the button.
    private func add(_ said: Utterance, isAside: Bool) {
        if followsTalk { topics.add(said, now: speech.feed.now) }
        journal?("utterance", ["who": name(said.voice), "start": said.start, "end": said.end, "text": said.text, "asked": said.endsAsQuestion, "ms": milliseconds(since: said.end)])
        let skip = gate.add(said, now: speech.feed.now, isContext: isAside && said.voice == .me)
        clarity.add(said, now: speech.feed.now, isPending: skip == nil)
        if let skip { journal?("skip", ["why": skip.rawValue, "end": said.end]) } else { journal?("candidate", ["end": said.end]) }
    }

    private func goOn() {
        guard machine.isOn else { return update() }
        for said in joiner.closed(now: speech.feed.now) { add(said, isAside: listening.me == .aside) }
        for (said, skip) in gate.release(now: speech.feed.now, othersSince: joiner.speakingSince(.them)) {
            journal?("skip", ["why": skip.rawValue, "who": name(said.voice), "end": said.end])
            if skip == .echo { clarity.forgetEcho(said) }
        }
        clarity.settle { gate.hasOpen($0) }
        while let (question, said) = gate.overdue(mode: settings.hints.mode, now: speech.feed.now, isGoingOn: isGoingOn) {
            journal?("overdue", ["end": said.end, "utterance": said.text])
            open(question, isOwn: said.voice == .me, isAsked: false, end: said.end)
        }
        askGate()
        askAboutExplanations()
        lookForTopic()
        update()
    }

    private func isGoingOn(_ voice: Voice) -> Bool { joiner.open(voice) != nil || joiner.speakingSince(voice) != nil }

    private func askGate() {
        guard machine.isOn, var request = gate.next(now: speech.feed.now) else { return }
        request.explains = clarity.explained(by: request)
        clarity.begin(request)
        if request.voice == .them, let turn = early, request.end >= turn.heard.end - 1 {
            if request.isAnswered(by: turn.heard) {
                // That is what it has answered.
                request.explains = turn.heard.explains
                (early, turn.request) = (nil, request)
                return tell(turn, run)
            }
            dropEarly("another text")
        }
        if request.voice == .them && request.isAsked && mayAskDirectly() {
            askDirectly(DirectTurn(request, sent: speech.feed.now, isEarly: false))
        } else {
            askGate(request)
        }
    }

    private func askGate(_ request: GateRequest) {
        let run = run, mode = settings.hints.mode, sent = speech.feed.now
        Task {
            let verdict = await pool.judge(GatePrompt.message(request, mode: mode))
            guard run == self.run else { return }
            journal?("gate", ["end": request.end, "sent": sent, "utterance": request.utterance, "answer": verdict.map { "\($0)" } ?? "none", "ms": milliseconds(since: sent)])
            let question = gate.answered(request.id, verdict, mode: mode, now: speech.feed.now)
            _ = settle(question, of: request, isAnswer: false)
            goOn()
        }
    }

    /// A question of the others that is over goes to the one who answers, without anybody before him. Whatever goes wrong until
    /// his first line, it goes the usual way instead, never both.
    private func askDirectly(_ turn: DirectTurn) {
        let run = run, hints = settings.hints
        if turn.explanation == nil { directAt.append(turn.sent) } else { explainedAt.append(turn.sent) }
        pool.reserveDirect()
        // Of an early one the phrase is still open.
        let open = [turn.request == nil ? nil : joiner.open(.them), joiner.open(.me)].compactMap(\.self)
        Task {
            // Nobody waits here for the notes to be read.
            var direct = DirectRequest(turn.heard, open: open, mode: hints.mode, length: hints.length)
            let found = indexedFiles == nil ? NoteSearch() : await indexer.search(forRarest: direct.words)
            guard run == self.run else { return }
            (direct.earlier, direct.notes, direct.map) = (AnswerRequest.recent(earlier, now: world.now()), found.isHit ? found.hits : [], map)
            turn.answer = await pool.direct(direct) { [self] head in
                turn.head = head
                tell(turn, run)
            } onBody: { [self] body in
                turn.body = body
                tell(turn, run)
            }
            turn.isOver = true
            tell(turn, run)
        }
    }

    /// Hands on what has come of an answer, once it is known that its question was one.
    private func tell(_ turn: DirectTurn, _ run: Int) {
        guard run == self.run, let request = turn.request, let head = turn.head else { return }
        if !turn.isTold {
            turn.isTold = true
            journal?("direct", [
                "end": request.end, "sent": turn.sent, "early": turn.isEarly, "utterance": request.utterance, "answer": "\(head)",
                "ms": milliseconds(since: turn.sent)
            ])
            turn.card = if let due = turn.explanation { read(head, due) } else { take(head, of: request) }
            goOn()
        }
        guard let (id, job) = turn.card, isWanted(id, job) else { return }
        if let body = turn.body {
            turn.body = nil
            if !body.isEmpty { bringUp(id, job) }
            wrote(id, job, body)
        }
        if turn.isOver {
            turn.card = nil
            job.work.append(Task { await finishDirect(id, job, turn.answer) })
        }
    }

    // MARK: - Before a question is over

    /// It is asked at once and shown only when the question turns out to be the same.
    private func foresee(_ phrase: HeardPhrase) {
        let now = speech.feed.now, said = joiner.foresee(phrase, now: now)
        guard phrase.voice == .them, let last = said.last, var request = gate.foresee(said, now: now), request.isAsked else { return }
        request.explains = clarity.explained(by: last)
        if let early, request.isAnswered(by: early.heard) { return }
        dropEarly("changed")
        if last.start >= wasted.end { wasted.count = 0 }
        if wasted.count >= Self.mostWasted || !mayAskDirectly() { return }
        let turn = DirectTurn(request, sent: now, isEarly: true)
        (early, wasted.end) = (turn, request.end)
        journal?("early", ["end": request.end, "sent": now, "utterance": request.utterance])
        askDirectly(turn)
    }

    /// Its process goes on to the end of the answer, but nobody hears of it.
    private func dropEarly(_ why: String) {
        guard let early else { return }
        self.early = nil
        wasted.count += 1
        journal?("early_dropped", ["end": early.heard.end, "why": why])
    }

    private func mayAskDirectly() -> Bool {
        directAt.removeAll { $0 < speech.feed.now - 60 }
        return directAt.count < Self.mostDirect && pool.isDirectFree()
    }

    /// The card of a question that is being answered already.
    private func take(_ head: DirectParser.Head, of request: GateRequest) -> (id: Int, job: Job)? {
        let verdict: GateVerdict
        switch head {
        case .unknown:
            if gate.isAsking(request.id) { askGate(request) }
            return nil
        case .nothing: verdict = .nothing
        case .unfinished: verdict = .unfinished
        case .look(let question), .answer(let question): verdict = .question(question)
        }
        let question = gate.answered(request.id, verdict, mode: settings.hints.mode, now: speech.feed.now), isAnswer = if case .answer = head { true } else { false }
        return settle(question, of: request, isAnswer: isAnswer)
    }

    /// It is known now what this was. `isAnswer`: its answer is on its way, and the card and its job are returned for that.
    private func settle(_ question: GateQuestion?, of request: GateRequest, isAnswer: Bool) -> (id: Int, job: Job)? {
        clarity.decided(request, isQuestion: question != nil)
        guard let question else { return nil }
        if question.isExplained, let asked = request.explains {
            switch improve(asked.id, question, ends: [request.end], isAnswer: isAnswer, isQuestion: request.isAsked || QuestionCue.asks(request.utterance)) {
            case .taken(let card): return card
            // It has been updated already or has no card any more. Then this is a question like any other.
            case .impossible: break
            }
        }
        let isOwn = request.voice == .me
        if isAnswer { return expect(question, isOwn: isOwn, isAsked: false, end: request.end) }
        open(question, isOwn: isOwn, isAsked: false, end: request.end)
        return nil
    }

    /// The words of a direct answer have come, or will not.
    private func finishDirect(_ id: Int, _ job: Job, _ answer: ClaudeAnswer?) async {
        guard case .answer(let parser, _) = answer else {
            // It has broken off. The question is known by now.
            bringUp(id, job)
            wrote(id, job, CardBody())
            if settings.hints.mode == .interview { job.question.kind = .general }
            return await self.answer(id, job)
        }
        if parser.isNone {
            let hints = settings.hints, route = HintRoute.afterNone(job.question, mode: hints.mode, isOwn: false, searchesDeeper: hints.searchesDeeper)
            bringUp(id, job)
            if route == .deeper { return finish(id, job, await lookDeeper(id, job, answerRequest(job))) }
        } else {
            bringUp(id, job)
        }
        finish(id, job, answer)
    }

    // MARK: - Explanations

    private func side(_ voice: Voice) -> Clarity.Side { (joiner.open(voice), isGoingOn(voice)) }

    /// What somebody has said about his question without asking anything, once he is through with it. A process stays free for
    /// the next question.
    private func askAboutExplanations() {
        while true {
            let now = speech.feed.now
            explainedAt.removeAll { $0 < now - 60 }
            let isFree = explainedAt.count < Self.mostExplained && pool.freeDirects > 1
            guard let due = clarity.due(now: isFree ? now : now - Self.mostPatience, side: side) else { return }
            if !isFree {
                clarity.nothingNew(due.id)
                kept(due.card, "nobody is free")
                continue
            }
            let turn = DirectTurn(due.request, sent: now, isEarly: false)
            turn.explanation = due
            explaining.insert(due.card)
            askDirectly(turn)
        }
    }

    private func kept(_ id: Int, _ why: String) { journal?("kept", ["card": id, "why": why]) }

    /// What the first line says about it. Whatever goes wrong, the card stays as it is.
    private func read(_ head: DirectParser.Head, _ due: Clarity.Due) -> (id: Int, job: Job)? {
        // Also when its card has gone meanwhile: nobody reads any more.
        explaining.remove(due.card)
        guard clarity.isReading(due.id) else {
            kept(due.card, clarity.knows(card: due.card) ? "updated already" : "not for the hints")
            return nil
        }
        let why: String
        switch head {
        case .answer(let question) where question.isExplained, .look(let question) where question.isExplained:
            let isAnswer = if case .answer = head { true } else { false }
            guard case .taken(let card) = improve(due.id, question, ends: due.ends, isAnswer: isAnswer) else { return nil }
            gate.remember(question.text, now: speech.feed.now)
            return card
        case .answer, .look: why = "another question"
        case .nothing, .unfinished: why = "nothing new"
        case .unknown: why = "no answer"
        }
        clarity.nothingNew(due.id)
        kept(due.card, why)
        return nil
    }

    private enum Improvement {
        /// The card and its job when the answer comes too.
        case taken((id: Int, job: Job)?)
        case impossible
    }

    /// The question of a card is known better now, once for a card. `isQuestion`: what was said about it asks something itself.
    /// Without the old card it gets one of its own.
    private func improve(_ asked: Int, _ question: GateQuestion, ends: [Double], isAnswer: Bool, isQuestion: Bool = false) -> Improvement {
        guard let id = clarity.card(of: asked), let end = ends.last else { return .impossible }
        clarity.update(asked)
        explaining.remove(id)
        guard let old = explainable[id], deck[id] != nil || jobs[id] === old else {
            if isQuestion {
                deck.forgetQuestion(id)
                return .impossible
            }
            kept(id, "closed")
            return .taken(nil)
        }
        ends.forEach { topics.opened(questionAt: $0) }
        questions += 1
        lastQuestion = (question.text, world.now())
        if jobs[id] === old && !old.hasWords && !old.isFinished {
            let job = takeOver(id, old, question, explainedAt: end)
            if isAnswer { return .taken((id, job)) }
            answerAnew(id, job)
            return .taken(nil)
        }
        // There are words already. They stay until the new ones are whole.
        let job = successor(of: old, question, explainedAt: end)
        job.isComing = true
        updates[id] = job
        if isAnswer { return .taken((id, job)) }
        job.work.append(Task { await answer(id, job) })
        return .taken(nil)
    }

    private func successor(of old: Job, _ question: GateQuestion, explainedAt end: Double?) -> Job {
        let job = Job(
            question, isOwn: old.isOwn, isAsked: old.isAsked, asked: old.asked, end: old.end, recording: old.recording,
            status: .waiting(pool.isWarm ? .thinking : .starting)
        )
        job.replaced = end.map { (old.question, $0) }
        return job
    }

    /// Whatever still comes for the old one is for nobody.
    private func takeOver(_ id: Int, _ old: Job, _ question: GateQuestion, explainedAt end: Double? = nil) -> Job {
        old.work.forEach { $0.cancel() }
        let job = successor(of: old, question, explainedAt: end)
        (job.isShown, job.isComing) = (old.isShown, old.isShown)
        jobs[id] = job
        deck.change(id, to: question.text, now: world.now())
        deck.update(id, status: job.status, now: world.now())
        return job
    }

    private func answerAnew(_ id: Int, _ job: Job) {
        bringUp(id, job)
        job.work.append(Task { await answer(id, job) })
    }

    private func dropUpdate(_ id: Int, _ why: String) {
        explainable[id] = nil
        guard let job = updates.removeValue(forKey: id) else { return }
        job.work.forEach { $0.cancel() }
        kept(id, why)
    }

    /// The better answer is there, or will not come: then the old one stays.
    private func finishUpdate(_ id: Int, _ job: Job, _ result: ClaudeAnswer?) {
        updates[id] = nil
        explainable[id] = nil
        defer { update() }
        guard case .answer(let parser, let notes) = result, !parser.isNone else {
            return kept(id, Self.reason(result))
        }
        let old = jobs[id]
        guard old != nil || deck[id] != nil else { return kept(id, "closed") }
        remember(job, parser, notes)
        (job.isFinished, job.hasWords) = (true, true)
        old?.work.forEach { $0.cancel() }
        jobs[id] = nil
        deck.replace(id, job.question.text, job.body, now: world.now())
        if let old, !old.isShown {
            // It has not had its turn yet.
            jobs[id] = job
            comeUp(id, job)
        }
        clarified(id, job)
        write(job)
    }

    private static func reason(_ result: ClaudeAnswer?) -> String {
        switch result {
        case .trouble(.limit): "limit"
        case .trouble: "trouble"
        case .dropped: "not in time"
        case .answer, nil: "nothing in the notes"
        }
    }

    private func clarified(_ id: Int, _ job: Job) {
        guard let replaced = job.replaced else { return }
        journal?("clarified", [
            "card": id, "question": job.question.text, "lead": job.body.lead, "points": job.body.points, "source": job.body.source, "ms": milliseconds(since: replaced.end)
        ])
    }

    /// The last word on its question, for the card and for what comes later.
    private func remember(_ job: Job, _ parser: AnswerParser, _ notes: [Int: NoteHit]) {
        job.body = parser.body
        job.body.source = SourceLine.text(parser, notes: notes, isRussian: settings.language == .ru, now: world.now())
        job.status = .done
        let old = job.replaced?.question.text
        earlier.removeAll { $0.question == old }
        earlier.append(.init(question: job.question.text, answer: job.body.lead, at: world.now()))
        earlier = AnswerRequest.recent(earlier, now: world.now())
        if followsTalk { topics.answered(job.question.text, job.body.lead, insteadOf: old, now: speech.feed.now) }
    }

    // MARK: - Topics

    /// A question that is being said, told from the rest or answered. `isSure`: not only what may turn out to be one.
    private func isQuestionOn(isSure: Bool = false) -> Bool {
        if early != nil || !updates.isEmpty || !explaining.isEmpty || clarity.isCollecting(side: side) || machine.hearingSince != nil || gate.hasQuestion(isSure: isSure) || jobs.values.contains(where: { !$0.isFinished }) { return true }
        return joiner.open(.them).map { $0.endsAsQuestion || !isSure && QuestionCue.asks($0.text) } == true
    }

    /// Only when nobody needs an answer, and with a process of its own.
    private func lookForTopic() {
        guard followsTalk else { return }
        let now = speech.feed.now
        topics.release(now: now, othersSince: joiner.speakingSince(.them))
        guard topicWork == nil, pool.isTopicFree(), let look = topics.look(now: now, isBusy: isQuestionOn()) else { return }
        let talk = talk
        topicWork = Task {
            let found = await indexer.search(forTopic: look.words)
            guard talk == self.talk else { return }
            defer { if talk == self.talk { topicWork = nil } }
            // The words took no time, but somebody may have begun to ask.
            guard !isQuestionOn(), let request = topics.request(look, found, now: speech.feed.now) else { return }
            let sent = speech.feed.now, asked = world.now(), questions = questions
            journal?("topic_asked", ["why": request.reason.rawValue, "sent": sent, "notes": request.notes.count, "score": request.notes.first?.score ?? 0])
            let answer = await pool.topic(request, length: settings.hints.length)
            guard talk == self.talk else { return }
            @MainActor func dropped(_ why: String) { journal?("topic_dropped", ["why": why, "ms": milliseconds(since: sent)]) }
            switch answer?.ending {
            case nil: dropped("no answer")
            case .nothing: dropped("nothing to say")
            case .malformed: dropped("malformed")
            case .hint where questions != self.questions || isQuestionOn(isSure: true): dropped("a question")
            case .hint(let hint):
                var body = hint.body
                body.source = SourceLine.text(hint.sources, isGeneral: hint.isGeneral, notes: answer?.notes ?? [:], isRussian: settings.language == .ru, now: world.now())
                guard let id = deck.showTopic(hint.subject, body, now: world.now()) else { return dropped("no room") }
                journal?("topic", ["card": id, "subject": hint.subject, "lead": body.lead, "points": body.points, "source": body.source, "ms": milliseconds(since: sent)])
                topics.showed(hint.subject, body.lead, now: speech.feed.now)
                earlier = AnswerRequest.recent(earlier + [.init(question: hint.subject, answer: body.lead, at: world.now())], now: world.now())
                if let folder = recorder.recordingFolder, let since = recorder.recordingSince {
                    write(HintsFile.Entry(time: asked.timeIntervalSince(since), question: hint.subject, isOwn: false, isTopic: true, body: body, status: .done), in: folder)
                }
                update()
            }
        }
    }

    // MARK: - Answers

    private func open(_ question: GateQuestion, isOwn: Bool, isAsked: Bool, end: Double) {
        guard let (id, job) = expect(question, isOwn: isOwn, isAsked: isAsked, end: end) else { return }
        comeUp(id, job)
        job.work.append(Task { await answer(id, job) })
    }

    /// Nil when it needs no card.
    private func expect(_ question: GateQuestion, isOwn: Bool, isAsked: Bool, end: Double) -> (id: Int, job: Job)? {
        let now = world.now()
        topics.opened(questionAt: end)
        if isAsked {
            // He may have mended it since.
            if [.noClaude, .oldClaude, .needsLogin].contains(pool.trouble) { pool.start(world.claude()) }
        } else if [.noClaude, .oldClaude, .needsLogin].contains(pool.trouble) {
            // The panel says so once. A card for every question would say nothing more.
            journal?("dropped", ["question": question.text, "why": "no claude"])
            return nil
        }
        lastQuestion = (question.text, now)
        questions += 1
        if let same = deck.repeated(question.text, isAsked: isAsked, now: now) {
            journal?("dropped", ["question": question.text, "why": "repeated", "card": same])
            update()
            return nil
        }
        let recording = recorder.recordingFolder.flatMap { folder in recorder.recordingSince.map { (folder: folder, since: $0) } }
        let asked = now.addingTimeInterval(-max(speech.feed.now - end, 0))
        let job = Job(question, isOwn: isOwn, isAsked: isAsked, asked: asked, end: end, recording: recording, status: .waiting(pool.isWarm ? .searching(folderName) : .starting))
        let id = deck.expect(question.text, now: now)
        jobs[id] = job
        if !isAsked {
            explainable = explainable.filter { clarity.knows(card: $0.key) }
            explainable[id] = job
            clarity.opened(id, question.text, voice: isOwn ? .me : .them, end: end)
        }
        journal?("question", ["card": id, "question": question.text, "terms": question.terms, "kind": question.kind.rawValue, "own": isOwn, "end": end])
        return (id, job)
    }

    /// Of a direct answer, once.
    private func bringUp(_ id: Int, _ job: Job) {
        if !job.isComing { comeUp(id, job) }
    }

    /// Shows the card when its turn has come.
    private func comeUp(_ id: Int, _ job: Job) {
        let now = world.now(), turn = job.isAsked ? now : deck.turn(now: now)
        job.isComing = true
        if turn <= now { show(id, job) } else {
            job.work.append(Task {
                try? await Task.sleep(for: .seconds(turn.timeIntervalSince(now)))
                if !Task.isCancelled { show(id, job) }
            })
        }
    }

    private var folderName: String { (settings.hints.mainFolder as NSString).lastPathComponent }

    /// The numbers begin again when the part is switched off and on, so an old answer could meet a new card.
    private func isWanted(_ id: Int, _ job: Job) -> Bool { jobs[id] === job || updates[id] === job }

    private func show(_ id: Int, _ job: Job) {
        guard isWanted(id, job), !job.isShown else { return }
        job.isShown = true
        deck.show(id, job.question.text, isOwn: job.isOwn)
        deck.update(id, body: job.body, status: job.status, now: world.now())
        if job.hasWords { logShown(id, job) }
        if job.isFinished { jobs[id] = nil }
        update()
    }

    /// The first words of the answer are before his eyes.
    private func logShown(_ id: Int, _ job: Job) { journal?("shown", ["card": id, "ms": milliseconds(since: job.end)]) }

    private func set(_ id: Int, _ job: Job, _ status: CardStatus, _ body: CardBody? = nil) {
        guard isWanted(id, job) else { return }
        (job.status, job.body) = (status, body ?? job.body)
        if job.isShown { deck.update(id, body: body, status: status, now: world.now()) }
    }

    private func drop(_ id: Int) {
        jobs.removeValue(forKey: id)?.work.forEach { $0.cancel() }
        deck.forget(id)
        if deck[id].map({ !CardDeck.isFinished($0.status) }) == true { deck.remove(id) }
    }

    private func answer(_ id: Int, _ job: Job) async {
        // After a start the folders are not known at once.
        if plan == nil, let folders { _ = await SystemTrack.wait(atMost: 3) { await folders.value } }
        guard isWanted(id, job) else { return }
        let began = speech.feed.now, hints = settings.hints, question = job.question
        let found = await indexer.search(for: question)
        guard isWanted(id, job) else { return }
        journal?("search", ["card": id, "hits": found.hits.count, "coverage": found.coverage, "ms": milliseconds(since: began)])
        var request = answerRequest(job)
        var route = HintRoute.first(question, mode: hints.mode, found: found, searchesDeeper: hints.searchesDeeper), result: ClaudeAnswer?
        if case .answer(let withNotes) = route {
            if withNotes { request.notes = found.hits }
            set(id, job, .waiting(pool.isWarm ? .thinking : .starting))
            update()
            result = await pool.answer(request, isOwn: job.isAsked) { [weak self] in self?.wrote(id, job, $0) }
            if case .answer(let parser, _) = result, parser.isNone {
                route = HintRoute.afterNone(question, mode: hints.mode, isOwn: job.isAsked, searchesDeeper: hints.searchesDeeper)
            }
        }
        if route == .deeper, isWanted(id, job) { result = await lookDeeper(id, job, request) }
        finish(id, job, result)
    }

    private func answerRequest(_ job: Job) -> AnswerRequest {
        let hints = settings.hints
        return AnswerRequest(question: job.question.text, mode: hints.mode, length: hints.length, map: map, earlier: AnswerRequest.recent(earlier, now: world.now()))
    }

    private func lookDeeper(_ id: Int, _ job: Job, _ request: AnswerRequest) async -> ClaudeAnswer {
        set(id, job, .waiting(.deeper), CardBody())
        journal?("deep", ["card": id])
        update()
        return await pool.lookDeeper(request, searched: job.question.terms, listing: await indexer.listing()) { [indexer] in
            await indexer.search([$0]).hits
        } onFind: { [weak self] in
            self?.journal?("deep", ["card": id, "find": $0])
        } onBody: { [weak self] in self?.wrote(id, job, $0) }
    }

    private func wrote(_ id: Int, _ job: Job, _ body: CardBody) {
        guard isWanted(id, job) else { return }
        if !body.isEmpty && !job.hasWords && updates[id] !== job {
            job.hasWords = true
            journal?("first_text", ["card": id, "ms": milliseconds(since: job.end)])
            if job.isShown { logShown(id, job) }
        }
        // Empty: another process begins from the first word.
        set(id, job, body.isEmpty ? .waiting(.thinking) : .writing, body)
        update()
    }

    /// Nil: nobody was asked, because nothing was found.
    private func finish(_ id: Int, _ job: Job, _ result: ClaudeAnswer?) {
        guard isWanted(id, job) else { return }
        if updates[id] === job { return finishUpdate(id, job, result) }
        switch result {
        case .answer(let parser, _) where parser.isNone:
            if followsTalk { topics.answered(job.question.text, "", now: speech.feed.now) }
            set(id, job, .none, parser.body)
        case .answer(let parser, let notes):
            remember(job, parser, notes)
            set(id, job, .done, job.body)
        case .trouble(.limit(let until)): set(id, job, .limit(until: until))
        case .trouble(let trouble): set(id, job, .trouble(trouble))
        case .dropped:
            journal?("dropped", ["card": id, "why": "not in time"])
            drop(id)
            clarity.forget(card: id)
            return update()
        case nil:
            if followsTalk { topics.answered(job.question.text, "", now: speech.feed.now) }
            set(id, job, .none, CardBody())
        }
        job.isFinished = true
        journal?("answer", [
            "card": id, "status": "\(job.status)", "lead": job.body.lead, "points": job.body.points, "source": job.body.source, "ms": milliseconds(since: job.end)
        ])
        if job.status == .done { clarified(id, job) } else if job.replaced != nil { kept(id, Self.reason(result)) }
        write(job)
        if job.isShown { jobs[id] = nil }
        update()
    }

    // MARK: - hints.md

    /// Only beside a recording that still goes on. Nothing is made there but this file.
    private func write(_ job: Job) {
        guard let recording = job.recording, recorder.recordingFolder == recording.folder else { return }
        write(HintsFile.Entry(
            time: job.asked.timeIntervalSince(recording.since), question: job.question.text, isOwn: job.isOwn, body: job.body, status: job.status
        ), insteadOf: job.replaced?.question.text, in: recording.folder)
    }

    private func write(_ entry: HintsFile.Entry, insteadOf old: String? = nil, in folder: URL) {
        var hints = file.flatMap { $0.folder == folder ? $0.hints : nil } ?? HintsFile()
        if let old { hints.entries.removeAll { $0.time == entry.time && $0.question == old } }
        // A later question may have been answered sooner.
        hints.entries.insert(entry, at: hints.entries.firstIndex { $0.time > entry.time } ?? hints.entries.count)
        file = (folder, hints)
        let text = hints.text(isRussian: settings.language == .ru)
        writing.async {
            let new = folder.appendingPathComponent("." + HintsFile.name + ".new"), place = folder.appendingPathComponent(HintsFile.name)
            do {
                try Data(text.utf8).write(to: new)
                if rename(new.path, place.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } catch {
                try? FileManager.default.removeItem(at: new)
                NSLog("Ithildin cannot write the hints beside the recording: %@", error.localizedDescription)
            }
        }
    }

    // MARK: - Notes

    /// Looking into all projects takes a while, so it does not happen here.
    private func readFolders() {
        foldersNumber += 1
        let number = foldersNumber, hints = settings.hints, make = world.projects
        let recordings = URL(fileURLWithPath: settings.recordingsFolder.isEmpty ? recorder.usualFolder : settings.recordingsFolder, isDirectory: true)
        folders = Task {
            let (found, plan) = await Task.detached {
                let list = make(recordings)
                return (hints.knowsProjects ? list.folders(hints) : [], list.plan(hints))
            }.value
            guard number == foldersNumber else { return }
            knownProjects = found.map { HintProject(path: $0.path, isTooWide: $0.isWide, isOn: $0.isOn) }
            // The names of a folder that has just been switched off are for nobody any more.
            if plan != mapped { (mapped, topNotes) = (plan, "") }
            if machine.isOn, plan != self.plan {
                self.plan = plan
                indexer.start(plan)
            }
            update()
            await drawMap()
        }
    }

    private func counted(_ count: HintIndexer.Count) {
        guard machine.isOn, count.isComplete else { return }
        indexedFiles = count.read
        update()
        Task {
            let mapped = mapped, names = await indexer.topNotes(longest: Self.longestMap)
            // The same ones in another order are no reason to tell everybody anew.
            guard machine.isOn, mapped == self.mapped, Set(names.split(separator: "\n")) != Set(topNotes.split(separator: "\n")) else { return }
            topNotes = names
            await drawMap()
        }
    }

    /// Out of what is known now. The folders and their notes come in any order, and the last one to come draws it whole.
    private func drawMap() async {
        guard let mapped else { return }
        mapNumber += 1
        let number = mapNumber, hints = settings.hints, names = topNotes
        let map = await Task.detached { ProjectList.map(hints, mapped, names: names, longest: Self.longestMap) }.value
        if number == mapNumber { self.map = map }
    }

    // MARK: - Time

    private func update() {
        // In the middle of it nothing is as it will be.
        if isTaking { return }
        schedule()
        let new = Shown(hints: hints, cards: deck.cards, projects: knownProjects, indexedFiles: indexedFiles)
        if new == shown { return }
        shown = new
        onChange()
    }

    /// A process that is not free now may be in a moment.
    private var explanationDeadline: Double? {
        clarity.nextDeadline(side: side).map { $0 > speech.feed.now ? $0 : speech.feed.now + 0.5 }
    }

    /// One look at the right moment. No timer at rest.
    private func schedule() {
        let now = world.now()
        let said = machine.isOn ? [joiner.nextDeadline, gate.nextDeadline(othersSince: joiner.speakingSince(.them)), gate.unfinishedDeadline(isGoingOn: isGoingOn), explanationDeadline].compactMap(\.self).min() : nil
        let next = [machine.nextDeadline, said.map { now.addingTimeInterval($0 - speech.feed.now) }, deck.nextEnd, speechEnds].compactMap(\.self).min().map { max($0, now.addingTimeInterval(0.01)) }
        timer?.invalidate()
        timer = .once(at: next) { [weak self] in self?.tick() }
    }

    private func tick() {
        let now = world.now()
        _ = deck.expire(now: now)
        if let end = speechEnds, end <= now {
            speechEnds = nil
            speech.stop()
        }
        if machine.isOn { take(.tick) }
        goOn()
    }
}
