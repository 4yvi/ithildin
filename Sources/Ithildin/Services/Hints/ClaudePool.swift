import Foundation
import HintCore

/// The processes of Claude Code the hints work with: one that tells questions from the rest and two that answer. They are
/// started and woken up beforehand, replaced before they remember too much, and started anew when they fail.
@MainActor
final class ClaudePool {
    struct Limits {
        var gate = Duration.seconds(2.5), firstWords = Duration.seconds(6), answer = Duration.seconds(20), warmUp = Duration.seconds(20)
        /// For everything a deep search does.
        var deep = Duration.seconds(25)
        /// A question waits this long for a process that is ready.
        var wait = Duration.seconds(25)
        /// After so many answers, or so many tokens read for one, a fresh process takes over.
        var gateTurns = 40, answerTurns = 8, gateTokens = 20_000, answerTokens = 30_000
        /// Starts after a failure within `failureWindow`.
        var restarts = 3, failureWindow = Duration.seconds(300)
        /// When nobody has said how long the limit lasts.
        var limitPause = 300.0
        var mostWaiting = 2
    }

    @MainActor private final class Worker {
        let process: ClaudeProcess
        var isWarm = false, isTaken = false
        var turns = 0, tokens = 0
        /// The pieces of notes it has seen, by their numbers.
        var notes: [Int: NoteHit] = [:]
        var knowsMap = false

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

    private var binary: ClaudeBinary?
    private var slots: [Slot] = []
    private var waiting: [Waiting] = [], count = 0
    private var limitEnds: Date?
    private var deepProcess: ClaudeProcess?, deepRunning = false, deepWaiting: CheckedContinuation<Bool, Never>?

    private(set) var trouble: HintTrouble? { didSet { if trouble != oldValue { onChange() } } }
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
            trouble = .noClaude
            return
        }
        (self.binary, trouble, limitEnds) = (binary, nil, nil)
        slots = [Slot(.gate), Slot(.answer), Slot(.answer)]
        let begun = slots
        begun.forEach(fill)
        if !begun.contains(where: { $0.worker != nil }) { return giveUp(.noClaude) }
        Task {
            if await binary.isNewEnough() { return }
            // Still the same start.
            if slots.first === begun.first { giveUp(.oldClaude) }
        }
    }

    /// Everybody who waits is told at once. `atOnce`: the app quits.
    func stop(atOnce: Bool = false) {
        empty(atOnce: atOnce)
        trouble = nil
    }

    /// Whether this is a question. Nil when there is no answer in time: then an obvious question has to go on without.
    func judge(_ message: String) async -> GateVerdict? {
        guard mayAsk(), case .ready(let slot, let worker) = await take(.gate, isOwn: false) else { return nil }
        let ending = await worker.process.ask(message, patience: .init(words: nil, whole: limits.gate))
        let isFine = settle(ending, slot, worker)
        guard isFine, case .done(let result) = ending else { return nil }
        return GateVerdict(result.text)
    }

    /// Writes a card. `onBody` gets it while it is written. The task may be cancelled: whoever has not begun does not begin.
    func answer(_ request: AnswerRequest, isOwn: Bool, onBody: @escaping (CardBody) -> Void) async -> ClaudeAnswer {
        var last = ClaudeAnswer.trouble(.silent)
        for _ in 0..<2 {
            guard mayAsk() else { return .trouble(trouble ?? .silent) }
            switch await take(.answer, isOwn: isOwn) {
            case .dropped: return .dropped
            case .nobody: return isOn || trouble != nil ? .trouble(trouble ?? .silent) : .dropped
            case .ready(let slot, let worker):
                if Task.isCancelled {
                    release(slot, worker)
                    return .dropped
                }
                let message = AnswerPrompt.message(request, first: worker.notes.count + 1, withMap: !worker.knowsMap)
                for note in message.notes { worker.notes[worker.notes.count + 1] = note }
                worker.knowsMap = true
                var parser = AnswerParser(length: request.length)
                let patience = ClaudeProcess.Patience(words: limits.firstWords, whole: limits.answer)
                let ending = await worker.process.ask(message.text, patience: patience) { onBody(parser.feed($0)) }
                let isFine = settle(ending, slot, worker)
                if isFine, case .done(let result) = ending {
                    // The whole text, whatever has come in pieces.
                    parser = AnswerParser(length: request.length)
                    parser.feed(result.text)
                    parser.finish()
                    return .answer(parser, notes: worker.notes)
                }
                if !isOn && trouble == nil { return .dropped }
                last = ClaudeAnswer(ending)
                if last != .trouble(.silent) { return last }
                // The other process begins from the first word.
                if !parser.body.isEmpty { onBody(CardBody()) }
            }
        }
        return last
    }

    /// Looks for what the quick search has not found. One at a time, a second one waits, a third one is dropped.
    func lookDeeper(
        _ request: AnswerRequest, searched: [String], listing: String, search: @escaping @Sendable (String) async -> [NoteHit],
        onFind: ([String]) -> Void, onBody: @escaping (CardBody) -> Void
    ) async -> ClaudeAnswer {
        guard mayAsk(), let binary else { return .trouble(trouble ?? .silent) }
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
        if Task.isCancelled || !isOn { return .dropped }
        guard let launch = try? binary.launch(.deep), let process = try? ClaudeProcess(launch) else { return .trouble(.silent) }
        deepProcess = process
        let deep = DeepSearch(process: process, patience: limits.deep, search: search)
        let answer = await deep.run(request, searched: searched, listing: listing, onFind: onFind, onBody: onBody)
        deepProcess = nil
        if !isOn { return trouble.map { .trouble($0) } ?? .dropped }
        if case .trouble(let trouble) = answer, trouble != .silent { note(trouble) }
        return answer
    }

    // MARK: - Troubles

    /// The limit is tried again when it should be over, and only because somebody asks.
    private func mayAsk() -> Bool {
        guard isOn else { return false }
        if case .limit = trouble, let limitEnds, now() >= limitEnds { (trouble, self.limitEnds) = (nil, nil) }
        return trouble == nil || trouble == .silent
    }

    private func note(_ trouble: HintTrouble) {
        if case .limit(let until) = trouble {
            limitEnds = until.map { max($0, now()) } ?? now().addingTimeInterval(limits.limitPause)
            self.trouble = trouble
        } else {
            giveUp(trouble)
        }
    }

    /// Nothing will get better by itself.
    private func giveUp(_ trouble: HintTrouble) {
        empty(atOnce: false)
        self.trouble = trouble
    }

    private func empty(atOnce: Bool) {
        let workers = slots.flatMap { [$0.worker, $0.next] }.compactMap(\.self)
        slots = []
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
        process.onGone = { [weak self, weak worker] in
            if let self, let worker, isMine(slot, worker) { replace(slot, worker, hasFailed: true) }
        }
        Task {
            let ending = await process.ask(slot.role.warmUp, patience: .init(words: nil, whole: limits.warmUp))
            if case .done = ending, isMine(slot, worker) {
                worker.isWarm = true
                if trouble == .silent { trouble = nil }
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
            if trouble == .silent { trouble = nil }
            release(slot, worker)
            return true
        case .refused(.login), .refused(.limit):
            if case .trouble(let trouble) = ClaudeAnswer(ending) { note(trouble) }
            // Asleep, but well: the limit ends some day.
            if isMine(slot, worker) && worker.process.isUsable && worker.isWarm { release(slot, worker) } else { replace(slot, worker, hasFailed: false) }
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
        if slot.worker == nil && (trouble == nil || trouble == .silent) { fill(slot) }
        moveOn(slot)
        if !slots.contains(where: { $0.role == slot.role && $0.worker != nil }) {
            if trouble == nil { trouble = .silent }
            let left = waiting.filter { $0.role == slot.role }
            waiting.removeAll { $0.role == slot.role }
            left.forEach { $0.continuation.resume(returning: .nobody) }
        }
    }

    private func release(_ slot: Slot, _ worker: Worker) {
        worker.isTaken = false
        guard isMine(slot, worker) else { return }
        let (turns, tokens) = slot.role == .gate ? (limits.gateTurns, limits.gateTokens) : (limits.answerTurns, limits.answerTokens)
        if slot.worker === worker && slot.next == nil && (worker.turns >= turns || worker.tokens > tokens) { fill(slot) }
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

    private func free(_ role: ClaudeBinary.Role) -> (Slot, Worker)? {
        for slot in slots where slot.role == role {
            if let worker = slot.worker, worker.isWarm, !worker.isTaken, worker.process.isUsable { return (slot, worker) }
        }
        return nil
    }

    private func take(_ role: ClaudeBinary.Role, isOwn: Bool) async -> Turn {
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
        let number = count, wait = limits.wait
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
