import Foundation
import HintCore
import NotchCore
import PixelCore

/// Hints that know a few questions by heart. Nothing is listened to and nobody is asked.
@MainActor
final class DemoHints: HintProviding {
    /// What `--hints` shows: every state of the mode, one after another.
    enum Look: String, CaseIterable {
        case off, ready, starting, meeting, hearing, searching, deeper, answer, none, limit, nologin, leaving, pinned, many

        private var isInMeeting: Bool { ![.off, .ready, .starting, .hearing, .nologin].contains(self) }

        /// What else goes on in the notch when nothing is said about it.
        var states: [StateID] { self == .off ? [.idle] : self == .hearing ? [.hear] : isInMeeting ? [.rec, .hint] : [.hint] }
    }

    var onChange: () -> Void = {}
    /// The states of the notch have to follow.
    var onStates: (StateID?) -> Void = { _ in }
    private(set) var cards: [HintCard] = []

    private unowned let world: DemoWorld
    private let look: Look?
    private var isOn: Bool
    private var isStarting: Bool
    private var heard = ""
    private var isHearing: Bool
    /// The microphone is off outside a meeting.
    private var isMuted = false, isOwnerMuted = false
    private var trouble: HintTrouble?
    private var lastID = 0
    private var hearing: Task<Void, Never>?
    private var answers: [Int: Task<Void, Never>] = [:]
    private var timer: Timer?
    private var settings: HintSettings { world.hintSettings }

    init(world: DemoWorld, look: Look?) {
        self.world = world
        self.look = look
        isHearing = look == .hearing || world.scene.states.contains(.hear)
        isOn = look.map { $0 != .off } ?? (isHearing || world.scene.states.contains(.hint))
        isStarting = look == .starting
        trouble = look == .nologin ? .needsLogin : look == .limit ? .limit(until: world.moment(minute: 840)) : nil
    }

    /// Once the language is known.
    func begin() {
        if isHearing { heard = sample(.status).question }
        cards = []
        switch look {
        case .starting: show(.status, .waiting(.starting))
        case .searching: show(.status, .waiting(.searching(folder)))
        case .deeper: show(.deep, .waiting(.deeper))
        case .answer: show(.status, left: 0.8)
        case .none?: show(.nothing, .none, left: 0.8)
        case .limit: show(.limit, .limit(until: world.moment(minute: 840)), left: 0.8)
        case .leaving: show(.sql, left: 0.12)
        case .pinned: show(.sql, left: 0.5, isPinned: true)
        case .many: for (index, topic) in [DemoWorld.HintTopic.sql, .cap, .twice, .status].enumerated() { show(topic, left: 0.3 + Double(index) * 0.2) }
        case .off, .ready, .meeting, .hearing, .nologin, nil: break
        }
        schedule()
    }

    private var folder: String { (settings.mainFolder as NSString).lastPathComponent }

    private func sample(_ topic: DemoWorld.HintTopic) -> DemoWorld.HintSample { DemoWorld.sample(topic, isRussian: world.isRussian) }

    private func show(_ topic: DemoWorld.HintTopic, _ status: CardStatus = .done, left: Double = 1, isPinned: Bool = false) {
        lastID += 1
        let sample = sample(topic), isWaiting = if case .waiting = status { true } else { false }
        var card = HintCard(id: lastID, question: sample.question, status: status, isPinned: isPinned)
        if !isWaiting && status != .limit(until: world.moment(minute: 840)) { card.body = sample.body.cut(to: settings.length) }
        let seconds = Double(settings.lifeSeconds) * left
        card.timer = isWaiting ? .idle : seconds == 0 ? .never : isPinned || world.scene.isFrozen ? .paused(left: seconds) : .running(endsAt: Date().addingTimeInterval(seconds))
        cards.append(card)
    }

    // MARK: - What the owner does

    var hints: HintState {
        let hearsRoom = isOn && !isHearing && !isMuted && !isInMeeting
        let phase: HintPhase = !isOn ? .off : isStarting ? .starting : isHearing ? .hearing
            : isInMeeting ? .meeting(isRecorded: world.active.contains(.rec)) : hearsRoom ? .room : .ready
        let isBusy = cards.contains { if case .waiting = $0.status { true } else { $0.status == .writing } }
        return HintState(
            phase: phase, trouble: isOn ? trouble : nil, isBusy: isBusy, heard: heard,
            microphone: isHearing ? .finish : isInMeeting ? .ask : isMuted ? .listen : .mute, hearsRoom: hearsRoom,
            owner: !isOn || !isInMeeting || world.active.contains(.rec) || settings.mode != .work ? .apart : isOwnerMuted ? .muted : .heard
        )
    }

    private var isInMeeting: Bool { world.active.contains { $0 == .rec || $0 == .call } }

    func setOn(_ isOn: Bool) {
        (self.isOn, isStarting, isHearing, heard, trouble) = (isOn, isOn, false, "", nil)
        isMuted = false
        hearing?.cancel()
        if !isOn {
            answers.values.forEach { $0.cancel() }
            answers = [:]
            cards.removeAll { $0.timer == .idle }
        }
        changed()
        if isOn { hearing = after(1.5) { $0.isStarting = false } }
    }

    func hearOwner(_ isWanted: Bool) {
        isOwnerMuted = !isWanted
        onChange()
    }

    func toggleMicrophone() {
        if !isOn { return }
        if !isHearing && !isInMeeting {
            isMuted.toggle()
            return onChange()
        }
        hearing?.cancel()
        if isHearing { return finish() }
        (isStarting, isHearing, heard) = (false, true, "")
        changed()
        let words = sample(settings.mode == .interview ? .twice : .status).question.split(separator: " ")
        hearing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            for word in words {
                if Task.isCancelled { return }
                self?.heard += (self?.heard.isEmpty == false ? " " : "") + word
                self?.onChange()
                try? await Task.sleep(for: .milliseconds(210))
            }
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { self?.finish() }
        }
    }

    private func finish() {
        let question = heard
        (isHearing, heard) = (false, "")
        changed()
        if !question.isEmpty { ask(question) }
    }

    func ask(_ text: String) {
        if !isOn { return }
        lastID += 1
        let id = lastID, sample = DemoWorld.sample(for: text, isRussian: world.isRussian)
        cards.append(HintCard(id: id, question: text, isOwn: true, status: .waiting(settings.mode == .interview ? .thinking : .searching(folder))))
        onChange()
        answers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, !Task.isCancelled else { return }
            if sample.isDeep && settings.searchesDeeper {
                edit(id) { $0.status = .waiting(.deeper) }
                try? await Task.sleep(for: .seconds(3))
            }
            await write(sample, to: id)
        }
    }

    /// Word by word, as an answer comes.
    private func write(_ sample: DemoWorld.HintSample, to id: Int) async {
        let whole = sample.body.cut(to: settings.length)
        var body = CardBody()
        if settings.mode == .work { body.source = Formatters(world.isRussian ? .ru : .en).searching(folder) }
        func type(_ text: String, _ put: (String) -> Void) async {
            var typed = ""
            for word in text.split(separator: " ") {
                if Task.isCancelled { return }
                typed += (typed.isEmpty ? "" : " ") + word
                put(typed)
                edit(id) { ($0.body, $0.status) = (body, .writing) }
                try? await Task.sleep(for: .milliseconds(28))
            }
        }
        await type(whole.lead) { body.lead = $0 }
        for point in whole.points {
            body.points.append("")
            await type(point) { body.points[body.points.count - 1] = $0 }
        }
        await type(whole.example) { body.example = $0 }
        if Task.isCancelled { return }
        answers[id] = nil
        let life = Double(settings.lifeSeconds)
        edit(id) { card in
            (card.body, card.status) = (whole, sample.isFound ? .done : .none)
            card.timer = life == 0 ? .never : card.isPinned || card.isHovered ? .paused(left: life) : .running(endsAt: Date().addingTimeInterval(life))
        }
        schedule()
    }

    func close(_ id: Int) {
        answers.removeValue(forKey: id)?.cancel()
        cards.removeAll { $0.id == id }
        schedule()
        onChange()
    }

    func pin(_ id: Int, _ isOn: Bool) { hold(id) { $0.isPinned = isOn } }
    func hover(_ id: Int, _ isOver: Bool) { hold(id) { $0.isHovered = isOver } }

    /// The time stands while something holds the card, and goes on from there.
    private func hold(_ id: Int, _ change: (inout HintCard) -> Void) {
        edit(id) { card in
            change(&card)
            let isHeld = card.isPinned || card.isHovered
            switch card.timer {
            case .running(let end) where isHeld: card.timer = .paused(left: max(0, end.timeIntervalSinceNow))
            case .paused(let left) where !isHeld && !world.scene.isFrozen: card.timer = .running(endsAt: Date().addingTimeInterval(left))
            default: break
            }
        }
        schedule()
    }

    func voices() -> Voices { world.voices() }

    var projects: [HintProject] {
        let home = NSHomeDirectory()
        return [("/Projects/star-map", false), ("/Projects/tea-garden", false), ("/Projects/moon-base", false), ("/Desktop", true)].map { path, isTooWide in
            let path = home + path
            let isOn = isTooWide ? settings.includedProjects.contains(path) : !settings.excludedProjects.contains(path)
            return HintProject(path: path, isTooWide: isTooWide, isOn: isOn)
        }
    }

    var indexedFiles: Int? { settings.knowsProjects ? 214 : 0 }

    // MARK: - Changes

    private func edit(_ id: Int, _ change: (inout HintCard) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        let before = cards[index]
        change(&cards[index])
        if cards[index] != before { onChange() }
    }

    private func changed() {
        onStates(!isOn ? nil : isHearing ? .hear : .hint)
        onChange()
    }

    private func after(_ seconds: Double, _ act: @escaping @MainActor (DemoHints) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            act(self)
            changed()
        }
    }

    /// One look when the next card is over.
    private func schedule() {
        timer?.invalidate()
        let ends = cards.compactMap { if case .running(let end) = $0.timer { end } else { nil } }
        timer = ends.min().map { end in
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.expire() } }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    private func expire() {
        let now = Date()
        cards.removeAll { if case .running(let end) = $0.timer { end <= now } else { false } }
        schedule()
        onChange()
    }
}
