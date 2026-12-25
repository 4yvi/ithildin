import AppKit
import CalendarCore
import NotchCore

/// Between the services and the notch: gathers the states, puts them into words and hands the buttons back.
@MainActor
final class IslandModel {
    let services: Services
    var settings: Settings {
        didSet {
            if settings == oldValue { return }
            onSettings(settings)
            servicesChanged()
        }
    }

    /// The states have changed. True when the owner has just pressed a button that has led to it.
    var onStates: ([StateID], Bool) -> Void = { _, _ in }
    /// Something else on the screen may have become different.
    var onContent: () -> Void = {}
    var onSettings: (Settings) -> Void = { _ in }

    private var active: [StateID] = []
    /// A service may need a moment to answer to a button.
    private var pressedAt = Date.distantPast

    init(services: Services, settings: Settings = Settings()) {
        self.services = services
        self.settings = settings
        for provider in services.all { provider.onChange = { [weak self] in self?.servicesChanged() } }
    }

    var builder: ContentBuilder { ContentBuilder(services: services, settings: settings) }

    /// Also has to be called once at the start.
    func servicesChanged() {
        if services.states.active == active { return onContent() }
        active = services.states.active
        let isAnswer = Date().timeIntervalSince(pressedAt) < 2
        pressedAt = .distantPast
        onStates(active, isAnswer)
    }

    func perform(_ action: StateAction) {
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
        if state == .offer { services.recorder.declineOffer() }
        if state == .stop { services.recorder.keepRecording() }
    }
}
