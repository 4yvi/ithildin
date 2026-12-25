import IthildinKit
import NotchCore

/// The real services. A part that has none yet answers through `NoServices`.
@MainActor
final class LiveServices {
    let claude: ClaudeService
    let states: LiveStates
    let services: Services

    init(home: HomeFolder) {
        let claude = ClaudeService(places: .current(home: home))
        states = LiveStates(sources: [
            LiveStates.Source(states: { [weak claude] in claude?.states ?? [:] }, expire: { [weak claude] in if $0 == .done { claude?.forgetDone() } })
        ])
        var services = NoServices.make()
        (services.states, services.claude) = (states, claude)
        (self.claude, self.services) = (claude, services)
    }

    func start() { claude.start() }
    func stop() { claude.stop() }
}
