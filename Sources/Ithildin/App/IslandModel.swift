import AppKit
import CalendarCore
import ClaudeCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore

/// Between the services and the notch: gathers the states, puts them into words and hands the buttons back.
@MainActor
final class IslandModel {
    let services: Services
    /// Something made up that is on the notch for a moment, while the owner tries the settings. The buttons in the
    /// notch belong to it.
    private(set) var guest: Services?
    /// What the notch shows right now.
    var shown: Services { guest ?? services }
    var settings: Settings {
        didSet {
            if settings == oldValue { return }
            onSettings(settings)
            servicesChanged()
        }
    }

    /// The states have changed. True when the owner has just pressed a button that has led to it.
    var onStates: ([StateID], Bool) -> Void = { _, _ in }
    /// A state that was on already has come once more.
    var onRepeated: (StateID) -> Void = { _ in }
    /// Something else on the screen may have become different.
    var onContent: () -> Void = {}
    var onSettings: (Settings) -> Void = { _ in }
    /// Called after everything above.
    var onChange: () -> Void = {}

    private var active: [StateID] = []
    private var hadHints = false
    /// Why the owner is asked whether to stop the recording.
    private var question: StopReason?
    /// Another transcript the notch says is ready.
    private var newTranscript: NewTranscript?
    /// The states of the real services when the guest came.
    private var activeBefore: [StateID] = []
    private var newsBefore: Set<News> = []
    /// The sessions of Claude that want something from the owner or have just finished.
    private var news: Set<News> = []
    /// The request that may be answered, and since when its buttons are where they are.
    private var front: (request: String, since: Date)?
    /// When the mouse button or the key that is down now went down.
    private var press: Date?
    /// A service may need a moment to answer to a button.
    private var pressedAt = Date.distantPast

    /// The owner has gone to another program, there is no need for the panel.
    var onLeave: () -> Void = {}
    /// The owner wants to read a recording.
    /// With a model: the transcript by it.
    var onRead: (RecordingText, String, SpeechModel?) -> Void = { _, _, _ in }
    var clock: () -> Date = { Date() }
    /// Nobody reads a request faster. A press that comes sooner was meant for what had been there before.
    static let shortestLook = 0.5
    /// With a shortcut he may be looking at something else.
    static let shortestLookForShortcuts = 1.0

    private struct News: Hashable {
        var state: StateID
        var id: String
    }

    init(services: Services, settings: Settings = Settings()) {
        self.services = services
        self.settings = settings
        for provider in services.all { provider.onChange = { [weak self] in self?.servicesChanged() } }
    }

    var builder: ContentBuilder { ContentBuilder(services: shown, settings: settings) }

    /// Also has to be called once at the start.
    func servicesChanged() {
        defer { onChange() }
        // What kind of talk it is was chosen for this one time.
        let hasHints = services.hints.hints.isOn, isOver = hadHints && !hasHints
        hadHints = hasHints
        if isOver && settings.hints.mode != HintSettings().mode { settings.hints.mode = HintSettings().mode }
        // Real news are more important than a trial.
        if guest != nil {
            let real = Self.news(services)
            if services.states.active != activeBefore || !real.isSubset(of: newsBefore) { guest = nil } else { newsBefore = real }
        }
        let before = news
        news = Self.news(shown)
        lookAtFront()
        let questionBefore = question
        question = shown.states.active.contains(.stop) ? shown.recorder.stopReason : nil
        let transcriptBefore = newTranscript
        newTranscript = shown.recorder.newTranscript
        if shown.states.active == active {
            onContent()
            let added = news.subtracting(before)
            if added.contains(where: { $0.state == .ask }) {
                onRepeated(.ask)
            } else if !added.isEmpty && settings.lightsUpWhenDone {
                onRepeated(.done)
            }
            // Now it stops without an answer: the card has to be seen, for as long as it says.
            if question != questionBefore && question != .silence && question != nil { onRepeated(.stop) }
            // The same state is about something else now, and that has not been on the card yet.
            if newTranscript != transcriptBefore && active.contains(.ready) { onRepeated(.ready) }
            return
        }
        active = shown.states.active
        let isAnswer = Date().timeIntervalSince(pressedAt) < 2
        pressedAt = .distantPast
        onStates(active, isAnswer)
    }

    /// The real things go on behind a trial.
    func secondPassed() {
        services.states.secondPassed()
        guest?.states.secondPassed()
    }

    /// Puts something made up on the notch, or takes it away.
    func invite(_ guest: Services?) {
        if guest == nil && self.guest == nil { return }
        self.guest?.all.forEach { $0.onChange = {} }
        self.guest = guest
        activeBefore = services.states.active
        newsBefore = Self.news(services)
        for provider in guest?.all ?? [] { provider.onChange = { [weak self] in self?.servicesChanged() } }
        active = shown.states.active
        news = Self.news(shown)
        newTranscript = shown.recorder.newTranscript
        lookAtFront()
        onStates(active, true)
        onChange()
    }

    private static func news(_ services: Services) -> Set<News> {
        Set(services.claude.sessions.compactMap { session in
            let state = ContentBuilder.state(of: session.status)
            return state == .ask || state == .done ? News(state: state, id: session.id + " " + (session.request?.id ?? "")) : nil
        })
    }

    private func lookAtFront() {
        let request = builder.sessions.first?.request?.id
        if request != front?.request { front = request.map { ($0, clock()) } }
    }

    /// The buttons of the panel have appeared, with the screen too, or others stand in their places now.
    func buttonsMoved() { front?.since = clock() }

    /// `ago`: seconds since a mouse button or a key went down. What counts is what was under the finger then, not when it
    /// goes up again.
    func pressBegan(ago: Double) { press = clock().addingTimeInterval(-ago) }
    func pressEnded() { press = nil }

    /// Only the request that is on the screen, and only after a look at it.
    private func answer(_ decision: PermissionDecision, _ request: String) {
        // VoiceOver presses without a mouse or a key.
        let now = press ?? clock()
        guard let front, front.request == request, shown.isDemo || now.timeIntervalSince(front.since) >= Self.shortestLook else {
            pressedAt = .distantPast
            return
        }
        shown.claude.answer(decision, request: request)
    }

    /// An answer to Claude. The keys come from anywhere, so the request has to have been there for longer, in a trial too.
    func performByShortcut(_ action: StateAction) {
        guard let front, clock().timeIntervalSince(front.since) >= Self.shortestLookForShortcuts else { return }
        let decision: PermissionDecision, request: String
        switch action {
        case .allow(let id): (decision, request) = (.allow, id)
        case .deny(let id): (decision, request) = (.deny, id)
        default: return
        }
        if front.request != request { return }
        pressedAt = Date()
        shown.claude.answer(decision, request: request)
    }

    func perform(_ action: StateAction) {
        let services = shown
        pressedAt = Date()
        switch action {
        case .allow(let request): answer(.allow, request)
        case .always(let request): answer(.always, request)
        case .deny(let request): answer(.deny, request)
        case .openHost(let session):
            services.claude.openHost(session: session)
            onLeave()
        case .openLink(let text):
            pressedAt = .distantPast
            // An event comes from other people: only addresses of web pages are opened.
            guard let link = URL(string: text), ["http", "https"].contains(link.scheme?.lowercased()) else { return }
            services.states.open(link)
            services.calendar.linkOpened(text)
        case .alreadyHere(let id): services.calendar.alreadyHere(id)
        case .askForCalendarAccess:
            pressedAt = .distantPast
            services.calendar.requestAccess()
        default: perform(action, with: services.recorder)
        }
    }

    func perform(_ action: HintAction) {
        let hints = shown.hints
        switch action {
        case .toggle: hints.setOn(!hints.hints.isOn)
        case .mode(let mode): settings.hints.mode = mode
        case .microphone: hints.toggleMicrophone()
        case .ask(let question): hints.ask(question)
        case .hearOwner(let isWanted): hints.hearOwner(isWanted)
        case .allowSound: shown.recorder.requestSoundAccess()
        }
    }

    /// The question of the owner moves the microphone and the columns beside it, and outside a meeting whoever is heard the
    /// microphone in the panel. Otherwise it is the recording.
    var voices: Voices {
        let recorded = shown.recorder.voices()
        if shown.hints.hints.phase != .hearing && !hearsRoom { return recorded }
        let own = shown.hints.voices().me ?? recorded.me
        return Voices(me: own, others: own, isOnHeadphones: true)
    }

    /// The hints listen outside a meeting. The shut notch says nothing of it.
    var hearsRoom: Bool { shown.hints.hints.hearsRoom }

    private func perform(_ action: StateAction, with recorder: any RecorderProviding) {
        switch action {
        case .record: recorder.start()
        case .notNow: recorder.declineOffer()
        case .dismissCutOff: recorder.dismissCutOff()
        case .stopRecording: recorder.stop()
        case .keepRecording: recorder.keepRecording()
        case .openSummary(let id): read(.summary, of: id, from: recorder)
        case .openTranscript(let id): read(.transcript, of: id, from: recorder)
        case .openVersion(let id, let model): read(.transcript, of: id, by: model, from: recorder)
        case .transcribe(let id): recorder.transcribe(id)
        case .later: recorder.putSummaryOff()
        default: break
        }
    }

    /// Opens the window with the texts, on this one. The panel must not cover it.
    func read(_ text: RecordingText, of id: String, by model: SpeechModel? = nil, from recorder: any RecorderProviding) {
        recorder.wasOpened(id)
        pressedAt = .distantPast
        onLeave()
        // There is nothing to read about a trial.
        if recorder === services.recorder { onRead(text, id, model) }
    }

    /// The card has not been answered in time.
    func timedOut(_ state: StateID) {
        if state == .offer { shown.recorder.declineOffer() }
        if state == .stop { shown.recorder.leaveStopUnanswered() }
    }
}
