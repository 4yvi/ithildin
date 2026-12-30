import Foundation
import HintCore

/// The processes of Claude Code the hints work with: two tell questions from the rest, two answer, and three do both at once. In a work meeting one more looks for topics.
/// They are started and woken up beforehand, replaced before they remember too much, and started anew when they fail.
@MainActor
final class ClaudePool {
    struct Limits {
        /// `gate` is for the wait and the answer together.
        var gate = Duration.seconds(3), firstWords = Duration.seconds(6), answer = Duration.seconds(20), warmUp = Duration.seconds(20)
        /// Until a direct answer has said what it is.
        var head = Duration.seconds(3)
        /// For everything a deep search does.
        var deep = Duration.seconds(25)
        /// A question waits this long for a process that is ready.
        var wait = Duration.seconds(25)
        /// After so many answers, or so many tokens read for one, a fresh process takes over.
        var gateTurns = 40, answerTurns = 8, gateTokens = 20_000, answerTokens = 30_000
        /// The more it has read, the later comes the first line, and a direct answer is all about that.
        var directTokens = 12_000
        /// A hint about a topic that takes longer comes too late.
        var topic = Duration.seconds(12), topicTokens = 20_000
        /// Starts after a failure within `failureWindow`.
        var restarts = 3, failureWindow = Duration.seconds(300)
        /// When nobody has said how long the limit lasts.
        var limitPause = 300.0
        var mostWaiting = 2
        /// One that has not said its version by then counts as new enough.
        var version = Duration.seconds(5)
    }

    @MainActor private final class Worker {
        let process: ClaudeProcess
        var isWarm = false, isTaken = false
        var turns = 0, tokens = 0
        /// The pieces of notes it has seen, by their numbers.
        var notes: [Int: NoteHit] = [:]
        /// The last one it was given. A better one may come when the notes have been read.
        var map = ""

        init(_ process: ClaudeProcess) { self.process = process }
    }

    /// The place of one process and of the one that will take over from it.
    @MainActor private final class Slot {
        let role: ClaudeBinary.Role
        var worker: Worker?, next: Worker?
        var failures: [ContinuousClock.Instant] = []

        init(_ role: ClaudeBinary.Role) { self.role = role }

        func forget(_ worker: Worker) {
            if self.worker === worker { (self.worker, next) = (next, nil) } else if next === worker { next = nil }
        }
    }

    private struct Waiting {
        var number: Int
        var role: ClaudeBinary.Role
        var isOwn: Bool
        var continuation: CheckedContinuation<Turn, Never>
    }

    private enum Turn { case ready(Slot, Worker), dropped, nobody }

    private let limits: Limits
    private let now: () -> Date
    /// After every change of `isWarm` and `trouble`.
    private let onChange: () -> Void
    /// What every answer has cost, those that only wake a process up too.
    var onUsage: (ClaudeBinary.Role, ClaudeResult) -> Void = { _, _ in }

    private var binary: ClaudeBinary?
    private var slots: [Slot] = []
    private var waiting: [Waiting] = [], count = 0
    /// Of the direct ones.
    private var reserved = 0
    private var limitEnds: Date?
    /// Topics are wanted, and since a limit was told, when they may be asked about again. They cost what the answers need.
    private var wantsTopics = false, topicsRestUntil: Date?
    private var deepProcess: ClaudeProcess?, deepRunning = false, deepWaiting: CheckedContinuation<Bool, Never>?

    /// What only time or the owner can mend.
    private var block: HintTrouble? { didSet { tell(oldValue ?? (deadRoles.isEmpty ? nil : .silent)) } }
    /// Those of whom no process works. An answer of the others does not mend that.
    private var deadRoles: Set<ClaudeBinary.Role> = [] { didSet { tell(block ?? (oldValue.isEmpty ? nil : .silent)) } }
    var trouble: HintTrouble? { block ?? (deadRoles.isEmpty ? nil : .silent) }
    private func tell(_ old: HintTrouble?) { if trouble != old { onChange() } }
    /// One start. What was asked in an earlier one is not for this one.
    private var run = 0
    /// Questions are answered without a wait from now on.
    private(set) var isWarm = false { didSet { if isWarm != oldValue { onChange() } } }

    init(limits: Limits = Limits(), now: @escaping () -> Date = Date.init, onChange: @escaping () -> Void = {}) {
        self.limits = limits
        self.now = now
        self.onChange = onChange
    }

    var isOn: Bool { !slots.isEmpty }

    /// Nil: Claude Code has not been found.
    func start(_ binary: ClaudeBinary?) {
        if isOn { return }
        guard let binary else {
            block = .noClaude
            return
        }
        (self.binary, block, limitEnds, topicsRestUntil, deadRoles) = (binary, nil, nil, nil, [])
        run += 1
        // Of each a second one stands by.
        slots = [Slot(.gate), Slot(.gate), Slot(.answer), Slot(.answer), Slot(.direct), Slot(.direct), Slot(.direct)] + (wantsTopics ? [Slot(.topic)] : [])
        let begun = slots
        begun.forEach(fill)
        if !begun.contains(where: { $0.worker != nil }) { return giveUp(.noClaude) }
        Task {
            if await binary.isNewEnough(patience: limits.version) { return }
            // Still the same start.
            if slots.first === begun.first { giveUp(.oldClaude) }
        }
    }

    /// Everybody who waits is told at once. `atOnce`: the app quits.
    func stop(atOnce: Bool = false) {
        empty(atOnce: atOnce)
        block = nil
    }

    /// Whether this is a question. Nil when there is no answer in time: then an obvious question has to go on without.
    func judge(_ message: String) async -> GateVerdict? {
        let end = ContinuousClock.now + limits.gate
        guard mayAsk(), case .ready(let slot, let worker) = await take(.gate, isOwn: false, wait: limits.gate) else { return nil }
        let ending = await worker.process.ask(message, patience: .init(words: nil, whole: end - .now))
        let isFine = settle(ending, slot, worker)
        guard isFine, case .done(let result) = ending else { return nil }
        return GateVerdict(result.text)
    }

    /// Writes a card. `onBody` gets it while it is written. The task may be cancelled: whoever has not begun does not begin.
    func answer(_ request: AnswerRequest, isOwn: Bool, onBody: @escaping (CardBody) -> Void) async -> ClaudeAnswer {
        let run = run
        var last = ClaudeAnswer.trouble(.silent)
        for _ in 0..<2 {
            guard mayAsk() else { return .trouble(trouble ?? .silent) }
            switch await take(.answer, isOwn: isOwn, wait: limits.wait) {
            case .dropped: return .dropped
            case .nobody: return isOver(run) ? .dropped : .trouble(trouble ?? .silent)
            case .ready(let slot, let worker):
                if Task.isCancelled {
                    release(slot, worker)
                    return .dropped
                }
                let message = AnswerPrompt.message(request, first: worker.notes.count + 1, withMap: worker.map != request.map)
                for note in message.notes { worker.notes[worker.notes.count + 1] = note }
                if !request.map.isEmpty { worker.map = request.map }
                var parser = AnswerParser(length: request.length)
                let patience = ClaudeProcess.Patience(words: limits.firstWords, whole: limits.answer)
                let ending = await worker.process.ask(message.text, patience: patience) {
                    // Another search may follow, and the closest thing is only for its end.
                    let body = parser.feed($0)
                    if !parser.isNone { onBody(body) }
                }
                let isFine = settle(ending, slot, worker)
                if isFine, case .done(let result) = ending {
                    // The whole text, whatever has come in pieces.
                    parser = AnswerParser(length: request.length)
                    parser.feed(result.text)
                    parser.finish()
                    return .answer(parser, notes: worker.notes)
                }
                if isOver(run) { return .dropped }
                last = ClaudeAnswer(ending)
                if last != .trouble(.silent) { return last }
                // The other process begins from the first word.
                if !parser.body.isEmpty { onBody(CardBody()) }
            }
        }
        return last
    }

    /// Whether `direct` would be asked at once.
    func isDirectFree() -> Bool {
        freeDirects > 0
    }

    /// Those that nobody has reserved.
    var freeDirects: Int {
        if !mayAsk() { return 0 }
        for slot in slots where slot.role == .direct && slot.worker == nil { fill(slot) }
        return slots.count { $0.role == .direct && $0.worker.map { $0.isWarm && !$0.isTaken && $0.process.isUsable } == true } - reserved
    }

    /// For a call of `direct` that follows in a moment.
    func reserveDirect() { reserved += 1 }

    /// Both in one message. `onHead` is told once what it is, `.unknown` when that does not come in time: then the question has
    /// to go the other way, and what still comes is dropped. Nil without a whole answer after that.
    func direct(_ request: DirectRequest, onHead: @escaping (DirectParser.Head) -> Void, onBody: @escaping (CardBody) -> Void) async -> ClaudeAnswer? {
        reserved = max(reserved - 1, 0)
        guard isDirectFree(), let (slot, worker) = free(.direct) else {
            onHead(.unknown)
            return nil
        }
        worker.isTaken = true
        let message = DirectPrompt.message(request, first: worker.notes.count + 1, withMap: worker.map != request.map)
        if !request.map.isEmpty { worker.map = request.map }
        for note in message.notes { worker.notes[worker.notes.count + 1] = note }
        var parser = DirectParser(), card = AnswerParser(length: request.length), told: DirectParser.Head?
        func tell(_ head: DirectParser.Head) {
            if told != nil { return }
            told = head
            onHead(head)
        }
        let timer = Task {
            try? await Task.sleep(for: limits.head)
            if !Task.isCancelled { tell(.unknown) }
        }
        let ending = await worker.process.ask(message.text, patience: .init(words: nil, whole: limits.answer)) { delta in
            let known = parser.rest.count
            parser.feed(delta)
            guard let head = parser.head else { return }
            tell(head)
            guard case .answer = told else { return }
            let body = card.feed(String(parser.rest.dropFirst(known)))
            if !card.isNone { onBody(body) }
        }
        timer.cancel()
        let isFine = settle(ending, slot, worker)
        guard isFine, case .done(let result) = ending else {
            tell(.unknown)
            return nil
        }
        parser = DirectParser()
        parser.feed(result.text)
        parser.finish()
        tell(parser.head ?? .unknown)
        guard case .answer = told, case .answer = parser.head else { return nil }
        card = AnswerParser(length: request.length)
        card.feed(parser.rest)
        card.finish()
        return card.isNone || !card.body.isEmpty ? .answer(card, notes: worker.notes) : nil
    }

    /// Looks for what the quick search has not found. One at a time, a second one waits, a third one is dropped.
    func lookDeeper(
        _ request: AnswerRequest, searched: [String], listing: String, search: @escaping @Sendable (String) async -> [NoteHit],
        onFind: ([String]) -> Void, onBody: @escaping (CardBody) -> Void
    ) async -> ClaudeAnswer {
        guard mayAsk(), let binary else { return .trouble(trouble ?? .silent) }
        let run = run
        if deepRunning {
            if deepWaiting != nil { return .dropped }
            guard await withCheckedContinuation({ deepWaiting = $0 }) else { return .dropped }
        }
        deepRunning = true
        defer {
            deepRunning = deepWaiting != nil
            deepWaiting?.resume(returning: true)
            deepWaiting = nil
        }
        if Task.isCancelled || run != self.run || !isOn { return .dropped }
        guard let launch = try? binary.launch(.deep), let process = try? ClaudeProcess(launch) else { return .trouble(.silent) }
        deepProcess = process
        process.onResult = { [weak self] in self?.onUsage(.deep, $0) }
        let deep = DeepSearch(process: process, patience: limits.deep, search: search)
        let answer = await deep.run(request, searched: searched, listing: listing, onFind: onFind, onBody: onBody)
        if deepProcess === process { deepProcess = nil }
        if isOver(run) { return .dropped }
        if case .trouble(let trouble) = answer, trouble != .silent { note(trouble) }
        return answer
    }

    // MARK: - Topics

    private static let shortestRest = 300.0

    /// One process of its own, only while it is wanted. Nobody hears of its troubles, and it never does the work of the others.
    func setTopics(_ areWanted: Bool) {
        if areWanted == wantsTopics { return }
        wantsTopics = areWanted
        if areWanted { return wakeTopics() }
        for slot in slots where slot.role == .topic { [slot.worker, slot.next].forEach { $0?.process.stop() } }
        slots.removeAll { $0.role == .topic }
    }

    private func wakeTopics() {
        guard wantsTopics, isOn, block == nil, !topicsRest else { return }
        if !slots.contains(where: { $0.role == .topic }) { slots.append(Slot(.topic)) }
        for slot in slots where slot.role == .topic && slot.worker == nil { fill(slot) }
    }

    private var topicsRest: Bool { topicsRestUntil.map { now() < $0 } == true }

    /// Whether `topic` would be asked at once.
    func isTopicFree() -> Bool {
        if !wantsTopics || block != nil || topicsRest { return false }
        wakeTopics()
        return free(.topic) != nil
    }

    /// Nil without an answer.
    func topic(_ request: TopicRequest, length: HintLength) async -> (ending: TopicHint.Ending, notes: [Int: NoteHit])? {
        guard isTopicFree(), let (slot, worker) = free(.topic) else { return nil }
        worker.isTaken = true
        let message = TopicPrompt.message(request, first: worker.notes.count + 1), first = worker.notes.count + 1
        for note in message.notes { worker.notes[worker.notes.count + 1] = note }
        let ending = await worker.process.ask(message.text, patience: .init(words: nil, whole: limits.topic))
        let isFine = settle(ending, slot, worker)
        guard isFine, case .done(let result) = ending else { return nil }
        // Only those of this message: an older one belongs to another moment of the talk.
        let known = Set(first..<(first + message.notes.count))
        return (TopicHint.read(result.text, known: known, length: length), worker.notes)
    }

    /// The first to do without when a limit is near: until it is over, or until the hints are switched on anew if nobody says when.
    private func restTopics(until end: Date?) {
        // A time that is over already says nothing.
        topicsRestUntil = end.map { max($0, now().addingTimeInterval(Self.shortestRest)) } ?? .distantFuture
        for slot in slots where slot.role == .topic { [slot.worker, slot.next].forEach { $0?.process.stop() } }
        slots.removeAll { $0.role == .topic }
    }

    // MARK: - Troubles

    /// The limit is tried again when it should be over, and only because somebody asks.
    private func mayAsk() -> Bool {
        guard isOn else { return false }
        if case .limit = block, let limitEnds, now() >= limitEnds { (block, self.limitEnds) = (nil, nil) }
        return block == nil
    }

    /// Switched off since then, not given up because of a trouble.
    private func isOver(_ run: Int) -> Bool { run != self.run || !isOn && block == nil }

    private func note(_ trouble: HintTrouble) {
        if case .limit(let until) = trouble {
            limitEnds = until.map { max($0, now()) } ?? now().addingTimeInterval(limits.limitPause)
            block = trouble
            restTopics(until: until)
        } else {
            giveUp(trouble)
        }
    }

    /// Nothing will get better by itself.
    private func giveUp(_ trouble: HintTrouble) {
        empty(atOnce: false)
        block = trouble
    }

    private func empty(atOnce: Bool) {
        let workers = slots.flatMap { [$0.worker, $0.next] }.compactMap(\.self)
        slots = []
        deadRoles = []
        reserved = 0
        workers.forEach { atOnce ? $0.process.stopNow() : $0.process.stop() }
        let left = waiting
        waiting = []
        left.forEach { $0.continuation.resume(returning: .nobody) }
        deepProcess?.stopNow()
        deepWaiting?.resume(returning: false)
        deepWaiting = nil
        isWarm = false
    }

    // MARK: - Processes

    private func isMine(_ slot: Slot, _ worker: Worker) -> Bool {
        slots.contains { $0 === slot } && (slot.worker === worker || slot.next === worker)
    }

    /// Starts what is missing: the process itself, or the one that takes over.
    private func fill(_ slot: Slot) {
        guard let binary, slots.contains(where: { $0 === slot }), slot.worker == nil || slot.next == nil else { return }
        slot.failures.removeAll { .now - $0 > limits.failureWindow }
        if slot.failures.count > limits.restarts { return }
        guard let launch = try? binary.launch(slot.role), let process = try? ClaudeProcess(launch) else {
            slot.failures.append(.now)
            return
        }
        let worker = Worker(process)
        if slot.worker == nil { slot.worker = worker } else { slot.next = worker }
        process.onResult = { [weak self, role = slot.role] in self?.onUsage(role, $0) }
        process.onGone = { [weak self, weak worker] in
            if let self, let worker, isMine(slot, worker) { replace(slot, worker, hasFailed: true) }
        }
        Task {
            let ending = await process.ask(slot.role.warmUp, patience: .init(words: nil, whole: limits.warmUp))
            if case .done = ending, isMine(slot, worker) {
                worker.isWarm = true
                deadRoles.remove(slot.role)
                moveOn(slot)
            } else {
                settle(ending, slot, worker)
            }
        }
    }

    /// Whether the process has answered. Otherwise there is another one in its place, or a trouble.
    @discardableResult
    private func settle(_ ending: ClaudeProcess.Ending, _ slot: Slot, _ worker: Worker) -> Bool {
        guard isMine(slot, worker) else {
            worker.process.stop()
            if case .done = ending { return true }
            return false
        }
        switch ending {
        case .done(let result):
            worker.turns += 1
            worker.tokens = result.inputTokens ?? 0
            release(slot, worker)
            return true
        case .refused(.limit(let until)) where slot.role == .topic: restTopics(until: until)
        // The others find out for themselves whether it is true of them.
        case .refused(.login) where slot.role == .topic: restTopics(until: nil)
        case .refused(.login), .refused(.limit):
            if case .trouble(let trouble) = ClaudeAnswer(ending) { note(trouble) }
            // Asleep, but well: the limit ends some day.
            if isMine(slot, worker) && worker.process.isUsable && worker.isWarm { release(slot, worker) } else { replace(slot, worker, hasFailed: false) }
        // A gate that is slow once is no reason to do without one.
        case .silent where [.gate, .direct, .topic].contains(slot.role) && worker.isWarm: replace(slot, worker, hasFailed: false)
        case .refused(.busy), .silent, .gone: replace(slot, worker, hasFailed: true)
        }
        return false
    }

    private func replace(_ slot: Slot, _ worker: Worker, hasFailed: Bool) {
        worker.process.stop()
        guard isMine(slot, worker) else { return }
        slot.forget(worker)
        if hasFailed { slot.failures.append(.now) }
        // With a limit there is nothing to wake it up with. The next question starts it.
        if slot.worker == nil && block == nil { fill(slot) }
        moveOn(slot)
        // Without the direct ones everything goes on as it would without them.
        if ![.direct, .topic].contains(slot.role), !slots.contains(where: { $0.role == slot.role && $0.worker != nil }) {
            deadRoles.insert(slot.role)
            let left = waiting.filter { $0.role == slot.role }
            waiting.removeAll { $0.role == slot.role }
            left.forEach { $0.continuation.resume(returning: .nobody) }
        }
    }

    private func release(_ slot: Slot, _ worker: Worker) {
        worker.isTaken = false
        guard isMine(slot, worker) else { return }
        let (turns, tokens) = switch slot.role {
        case .gate: (limits.gateTurns, limits.gateTokens)
        // Most of what it is asked costs next to nothing.
        case .direct: (Int.max, limits.directTokens)
        case .topic: (Int.max, limits.topicTokens)
        case .answer, .deep: (limits.answerTurns, limits.answerTokens)
        }
        if slot.worker === worker && slot.next == nil && (worker.turns >= turns || worker.tokens > tokens) {
            // Nobody waits for this one, so the new one does not have to stand by before the old one goes.
            if slot.role == .topic { return replace(slot, worker, hasFailed: false) }
            fill(slot)
        }
        moveOn(slot)
    }

    /// The fresh one takes over once it is awake and the old one is free. Then those who wait get theirs.
    private func moveOn(_ slot: Slot) {
        if let next = slot.next, next.isWarm, let old = slot.worker, !old.isTaken {
            (slot.worker, slot.next) = (next, nil)
            old.process.stop()
        }
        while let index = waiting.firstIndex(where: { $0.role == slot.role && $0.isOwn }) ?? waiting.firstIndex(where: { $0.role == slot.role }),
              let free = free(slot.role) {
            free.1.isTaken = true
            waiting.remove(at: index).continuation.resume(returning: .ready(free.0, free.1))
        }
        isWarm = [ClaudeBinary.Role.gate, .answer].allSatisfy { role in slots.contains { $0.role == role && $0.worker?.isWarm == true } }
    }

    /// The one that has read the least: it answers first.
    private func free(_ role: ClaudeBinary.Role) -> (Slot, Worker)? {
        var best: (Slot, Worker)?
        for slot in slots where slot.role == role {
            guard let worker = slot.worker, worker.isWarm, !worker.isTaken, worker.process.isUsable else { continue }
            if worker.tokens < best?.1.tokens ?? .max { best = (slot, worker) }
        }
        return best
    }

    private func take(_ role: ClaudeBinary.Role, isOwn: Bool, wait: Duration) async -> Turn {
        // After a limit, or when there have been too many failures for a while.
        for slot in slots where slot.role == role && slot.worker == nil { fill(slot) }
        if let (slot, worker) = free(role) {
            worker.isTaken = true
            return .ready(slot, worker)
        }
        guard slots.contains(where: { $0.role == role && $0.worker != nil }) else { return .nobody }
        let others = waiting.filter { $0.role == role }
        if others.count >= limits.mostWaiting {
            guard let last = others.first(where: { !$0.isOwn }) ?? (isOwn ? others.first : nil) else { return .dropped }
            waiting.removeAll { $0.number == last.number }
            last.continuation.resume(returning: .dropped)
        }
        count += 1
        let number = count
        let timer = Task {
            try? await Task.sleep(for: wait)
            if Task.isCancelled { return }
            guard let index = waiting.firstIndex(where: { $0.number == number }) else { return }
            waiting.remove(at: index).continuation.resume(returning: .nobody)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { waiting.append(Waiting(number: number, role: role, isOwn: isOwn, continuation: $0)) }
    }
}
