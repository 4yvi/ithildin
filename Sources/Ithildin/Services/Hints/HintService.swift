import AVFoundation
import Foundation
import HintCore
import NotchCore
import PixelCore

/// Listens for questions and writes short answers. What it decides is in `HintMachine`, `GateQueue` and `CardDeck`; here is
/// what they need: ears, the speech helper, the notes and Claude Code.
@MainActor
final class HintService: HintProviding {
    /// A question on its way to its card.
    private final class Job {
        let question: GateQuestion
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
        var isShown = false, hasWords = false, isFinished = false
        var work: [Task<Void, Never>] = []

        init(_ question: GateQuestion, isOwn: Bool, isAsked: Bool, asked: Date, end: Double, recording: (folder: URL, since: Date)?, status: CardStatus) {
            (self.question, self.isOwn, self.isAsked, self.asked) = (question, isOwn, isAsked, asked)
            (self.end, self.recording, self.status) = (end, recording, status)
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
    private let loudest = Loudest()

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
    private var lastQuestion: (text: String, at: Date)?
    private var earlier: [AnswerRequest.Earlier] = []
    private var folders: Task<Void, Never>?, foldersNumber = 0, map = ""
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

    var hints: HintState { machine.state(trouble: machine.isOn ? trouble : nil, isBusy: deck.isBusy || jobs.values.contains { !$0.isFinished }) }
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

    func voices() -> Voices { Voices(me: machine.hearingSince == nil ? nil : loudest.take()) }

    func setOn(_ isOn: Bool) { if isEnabled || !isOn { take(.setOn(isOn)) } }

    func toggleMicrophone() {
        if !isEnabled { return }
        microphoneTrouble = nil
        take(.microphone)
    }

    func ask(_ text: String) { if isEnabled { take(.typed(text)) } }

    func close(_ id: Int) {
        // Without its card a question that has no answer yet needs none.
        if let job = jobs[id], !job.isFinished { drop(id) }
        deck.close(id)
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

    /// A call or a recording has begun or ended.
    func recorderChanged() {
        let isRecorded = recorder.running != nil
        take(.meeting(isOn: isRecorded || recorder.call != nil, isRecorded: isRecorded))
    }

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

    private func take(_ input: HintMachine.Input) {
        inputs.append(input)
        // An effect may bring the next one at once.
        if isTaking { return }
        isTaking = true
        while !inputs.isEmpty {
            let wasHearing = machine.hearingSince != nil
            let effects = machine.take(inputs.removeFirst(), now: world.now())
            // From now on what he says is his question.
            if !wasHearing && machine.hearingSince != nil { endUtterance(.me) }
            effects.forEach(perform)
        }
        isTaking = false
        update()
    }

    private func perform(_ effect: HintMachine.Effect) {
        switch effect {
        case .start: begin()
        case .stop: end()
        case .listen(let listening): listen(listening)
        case .flush: flush()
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
        deck.dropUnfinished()
        (joiner, gate, earlier, lastQuestion, speechEnds) = (UtteranceJoiner(), GateQueue(), [], nil, nil)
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

    private func listen(_ new: HintMachine.Listening) {
        let old = listening
        listening = new
        if new != .nothing {
            speechEnds = nil
            speech.start()
        }
        if new.others != old.others {
            if old.others == .own { hear(others: false) }
            if old.others != nil { speech.reset(.them) }
            endUtterance(.them)
            if new.others == .own { hear(others: true) } else { callTrouble = nil }
        }
        if new.me != old.me {
            endUtterance(.me)
            if old.me == .own { inOrder(&microphoneSteps) { await $0.microphone.stop() } }
            if old.me != nil { inOrder(&microphoneSteps) { $0.speech.reset(.me) } }
            if new.me == .own { inOrder(&microphoneSteps) { if $0.listening.me == .own { $0.microphone.start() } } }
        }
        if [new.others, new.me].contains(.recording) { recorder.tap.connect(sink()) } else { recorder.tap.disconnect() }
        if new == .nothing {
            // Another question may follow soon, and loading the model again would take its time.
            if old.me == .own && machine.isOn { speechEnds = world.now().addingTimeInterval(world.speechLife) } else { speech.stop() }
        }
    }

    private func hear(others isOn: Bool) {
        inOrder(&callSteps) { service in
            if !isOn { return await service.callEar.stop() }
            // A recording that has just ended may still hold the sound of the Mac. Its files may take much longer than that.
            let closed = Task { await service.recorder.soundClosed() }
            _ = await SystemTrack.wait(atMost: 5) { await closed.value }
            if service.listening.others == .own { service.callEar.start() }
        }
    }

    /// The last words of his question. Sound that comes after a flush would belong to the next phrase.
    private func flush() {
        if listening.me != .own { return speech.flush(.me) }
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
        case .on: nil
        case .notAllowed: .needsCallAudio
        case .failed: .callIsLost
        case .endedByOwner: .callEndedByOwner
        }
        update()
    }

    private func microphone(_ event: HintEarEvent) {
        if case .failed(let why) = event { NSLog("Ithildin cannot open the microphone for a question: %@", why) }
        guard listening.me == .own else { return }
        microphoneTrouble = event == .on ? nil : .needsMicrophone
        if event == .on { update() } else { take(.deaf) }
    }

    // MARK: - What is heard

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
        case .speech(.me, _) where listening.me != .recording: return
        case .phrase(let phrase) where phrase.voice == .me && listening.me != .recording: return
        case .speech(let voice, let start): joiner.speechBegan(voice, at: start)
        case .quiet(let voice): joiner.quiet(voice)
        case .phrase(let phrase):
            log(phrase)
            gate.hear(phrase)
            joiner.add(phrase)
        }
        goOn()
    }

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
    private func endUtterance(_ voice: Voice) { if let said = joiner.flush(voice) { add(said) } }

    private func add(_ said: Utterance) {
        journal?("utterance", ["who": name(said.voice), "start": said.start, "end": said.end, "text": said.text, "ms": milliseconds(since: said.end)])
        if let skip = gate.add(said, now: speech.feed.now) { journal?("skip", ["why": skip.rawValue, "end": said.end]) } else { journal?("candidate", ["end": said.end]) }
    }

    private func goOn() {
        guard machine.isOn else { return update() }
        joiner.closed(now: speech.feed.now).forEach(add)
        for (said, skip) in gate.release(now: speech.feed.now, othersSince: joiner.speakingSince(.them)) {
            journal?("skip", ["why": skip.rawValue, "who": name(said.voice), "end": said.end])
        }
        askGate()
        update()
    }

    private func askGate() {
        guard machine.isOn, let request = gate.next(now: speech.feed.now) else { return }
        let run = run, mode = settings.hints.mode, sent = speech.feed.now
        Task {
            let verdict = await pool.judge(GatePrompt.message(request, mode: mode))
            guard run == self.run else { return }
            journal?("gate", ["end": request.end, "sent": sent, "utterance": request.utterance, "answer": verdict.map { "\($0)" } ?? "none", "ms": milliseconds(since: sent)])
            let question = gate.answered(request.id, verdict, mode: mode, now: speech.feed.now)
            if let question { open(question, isOwn: request.voice == .me, isAsked: false, end: request.end) }
            goOn()
        }
    }

    // MARK: - Answers

    private func open(_ question: GateQuestion, isOwn: Bool, isAsked: Bool, end: Double) {
        let now = world.now()
        if isAsked {
            // He may have mended it since.
            if [.noClaude, .oldClaude, .needsLogin].contains(pool.trouble) { pool.start(world.claude()) }
        } else if [.noClaude, .oldClaude, .needsLogin].contains(pool.trouble) {
            // The panel says so once. A card for every question would say nothing more.
            journal?("dropped", ["question": question.text, "why": "no claude"])
            return
        }
        lastQuestion = (question.text, now)
        if let same = deck.repeated(question.text, now: now) {
            journal?("dropped", ["question": question.text, "why": "repeated", "card": same])
            return update()
        }
        let recording = recorder.recordingFolder.flatMap { folder in recorder.recordingSince.map { (folder: folder, since: $0) } }
        let asked = now.addingTimeInterval(-max(speech.feed.now - end, 0))
        let job = Job(question, isOwn: isOwn, isAsked: isAsked, asked: asked, end: end, recording: recording, status: .waiting(pool.isWarm ? .searching(folderName) : .starting))
        let id = deck.expect(question.text, now: now)
        jobs[id] = job
        journal?("question", ["card": id, "question": question.text, "terms": question.terms, "kind": question.kind.rawValue, "own": isOwn, "end": end])
        let turn = isAsked ? now : deck.turn(now: now)
        if turn <= now { show(id, job) } else {
            job.work.append(Task {
                try? await Task.sleep(for: .seconds(turn.timeIntervalSince(now)))
                if !Task.isCancelled { show(id, job) }
            })
        }
        job.work.append(Task { await answer(id, job) })
    }

    private var folderName: String { (settings.hints.mainFolder as NSString).lastPathComponent }

    /// The numbers begin again when the part is switched off and on, so an old answer could meet a new card.
    private func isWanted(_ id: Int, _ job: Job) -> Bool { jobs[id] === job }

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
        if deck[id].map({ !CardDeck.isFinished($0.status) }) == true { deck.close(id) }
    }

    private func answer(_ id: Int, _ job: Job) async {
        // After a start the folders are not known at once.
        if plan == nil, let folders { _ = await SystemTrack.wait(atMost: 3) { await folders.value } }
        guard isWanted(id, job) else { return }
        let began = speech.feed.now, hints = settings.hints, question = job.question
        let found = await indexer.search(for: question)
        guard isWanted(id, job) else { return }
        journal?("search", ["card": id, "hits": found.hits.count, "coverage": found.coverage, "ms": milliseconds(since: began)])
        var request = AnswerRequest(question: question.text, mode: hints.mode, length: hints.length, map: map, earlier: AnswerRequest.recent(earlier, now: world.now()))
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
        if route == .deeper, isWanted(id, job) {
            set(id, job, .waiting(.deeper), CardBody())
            journal?("deep", ["card": id])
            update()
            result = await pool.lookDeeper(request, searched: question.terms, listing: await indexer.listing()) { [indexer] in
                await indexer.search([$0]).hits
            } onFind: { [weak self] in
                self?.journal?("deep", ["card": id, "find": $0])
            } onBody: { [weak self] in self?.wrote(id, job, $0) }
        }
        finish(id, job, result)
    }

    private func wrote(_ id: Int, _ job: Job, _ body: CardBody) {
        guard isWanted(id, job) else { return }
        if !body.isEmpty && !job.hasWords {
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
        switch result {
        case .answer(let parser, _) where parser.isNone: set(id, job, .none, parser.body)
        case .answer(let parser, let notes):
            var body = parser.body
            body.source = SourceLine.text(parser, notes: notes, isRussian: settings.language == .ru, now: world.now())
            earlier.append(.init(question: job.question.text, answer: body.lead, at: world.now()))
            earlier = AnswerRequest.recent(earlier, now: world.now())
            set(id, job, .done, body)
        case .trouble(.limit(let until)): set(id, job, .limit(until: until))
        case .trouble(let trouble): set(id, job, .trouble(trouble))
        case .dropped:
            journal?("dropped", ["card": id, "why": "not in time"])
            drop(id)
            return update()
        case nil: set(id, job, .none, CardBody())
        }
        job.isFinished = true
        journal?("answer", [
            "card": id, "status": "\(job.status)", "lead": job.body.lead, "points": job.body.points, "source": job.body.source, "ms": milliseconds(since: job.end)
        ])
        write(job)
        if job.isShown { jobs[id] = nil }
        update()
    }

    // MARK: - hints.md

    /// Only beside a recording that still goes on. Nothing is made there but this file.
    private func write(_ job: Job) {
        guard let recording = job.recording, recorder.recordingFolder == recording.folder else { return }
        var hints = file.flatMap { $0.folder == recording.folder ? $0.hints : nil } ?? HintsFile()
        let entry = HintsFile.Entry(
            time: job.asked.timeIntervalSince(recording.since), question: job.question.text, isOwn: job.isOwn, body: job.body, status: job.status
        )
        // A later question may have been answered sooner.
        hints.entries.insert(entry, at: hints.entries.firstIndex { $0.time > entry.time } ?? hints.entries.count)
        file = (recording.folder, hints)
        let text = hints.text(isRussian: settings.language == .ru)
        writing.async {
            let new = recording.folder.appendingPathComponent("." + HintsFile.name + ".new"), place = recording.folder.appendingPathComponent(HintsFile.name)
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
            let (found, plan, map) = await Task.detached {
                let list = make(recordings)
                return (hints.knowsProjects ? list.folders(hints) : [], list.plan(hints), ProjectList.map(hints))
            }.value
            guard number == foldersNumber else { return }
            (knownProjects, self.map) = (found.map { HintProject(path: $0.path, isTooWide: $0.isWide, isOn: $0.isOn) }, map)
            if machine.isOn, plan != self.plan {
                self.plan = plan
                indexer.start(plan)
            }
            update()
        }
    }

    private func counted(_ count: HintIndexer.Count) {
        guard machine.isOn, count.isComplete else { return }
        indexedFiles = count.read
        update()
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

    /// One look at the right moment. No timer at rest.
    private func schedule() {
        let now = world.now()
        let said = machine.isOn ? [joiner.nextDeadline, gate.nextDeadline(othersSince: joiner.speakingSince(.them))].compactMap(\.self).min() : nil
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
