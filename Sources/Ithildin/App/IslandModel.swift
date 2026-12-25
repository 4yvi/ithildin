import AppKit
import CalendarCore
import NotchCore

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
    /// The states of the real services when the guest came.
    private var activeBefore: [StateID] = []
    /// The sessions of Claude that wait for the owner.
    private var asking: Set<String> = []
    /// A service may need a moment to answer to a button.
    private var pressedAt = Date.distantPast

    init(services: Services, settings: Settings = Settings()) {
        self.services = services
        self.settings = settings
        for provider in services.all { provider.onChange = { [weak self] in self?.servicesChanged() } }
    }

    var builder: ContentBuilder { ContentBuilder(services: shown, settings: settings) }

    /// Also has to be called once at the start.
    func servicesChanged() {
        defer { onChange() }
        // Real news are more important than a trial.
        if guest != nil && services.states.active != activeBefore { guest = nil }
        let before = asking
        asking = Self.asking(shown)
        if shown.states.active == active {
            onContent()
            if active.contains(.ask) && !asking.isSubset(of: before) { onRepeated(.ask) }
            return
        }
        active = shown.states.active
        let isAnswer = Date().timeIntervalSince(pressedAt) < 2
        pressedAt = .distantPast
        onStates(active, isAnswer)
    }

    /// Puts something made up on the notch, or takes it away.
    func invite(_ guest: Services?) {
        if guest == nil && self.guest == nil { return }
        self.guest?.all.forEach { $0.onChange = {} }
        self.guest = guest
        activeBefore = services.states.active
        for provider in guest?.all ?? [] { provider.onChange = { [weak self] in self?.servicesChanged() } }
        active = shown.states.active
        asking = Self.asking(shown)
        onStates(active, true)
        onChange()
    }

    private static func asking(_ services: Services) -> Set<String> {
        Set(services.claude.sessions.filter { ContentBuilder.state(of: $0.status) == .ask }.map(\.id))
    }

    func perform(_ action: StateAction) {
        let services = shown
        pressedAt = Date()
        switch action {
        case .allow(let session): services.claude.answer(.allow, session: session)
        case .always(let session): services.claude.answer(.always, session: session)
        case .deny(let session): services.claude.answer(.deny, session: session)
        case .openHost(let session): services.claude.openHost(session: session)
        case .record: services.recorder.start()
        case .notNow: services.recorder.declineOffer()
        case .stopRecording: services.recorder.stop()
        case .keepRecording: services.recorder.keepRecording()
        case .openSummary(let id): services.recorder.openSummary(id)
        case .later: services.recorder.putSummaryOff()
        case .openLink(let text):
            pressedAt = .distantPast
            // An event comes from other people: only addresses of web pages are opened.
            if let link = URL(string: text), ["http", "https"].contains(link.scheme?.lowercased()) { services.states.open(link) }
        case .askForCalendarAccess:
            pressedAt = .distantPast
            services.calendar.requestAccess()
        }
    }

    /// The card has not been answered in time.
    func timedOut(_ state: StateID) {
        if state == .offer { shown.recorder.declineOffer() }
        if state == .stop { shown.recorder.keepRecording() }
    }
}
