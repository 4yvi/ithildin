import IthildinKit
import NotchCore

/// The real services. A part that has none yet answers through `NoServices`.
@MainActor
final class LiveServices {
    let claude: ClaudeService
    let recorder: RecorderService
    let states: LiveStates
    let services: Services

    init(home: HomeFolder) {
        let claude = ClaudeService(places: .current(home: home)), recorder = RecorderService(world: .live(home: home))
        states = LiveStates(sources: [
            LiveStates.Source(states: { [weak claude] in claude?.states ?? [:] }, expire: { [weak claude] in if $0 == .done { claude?.forgetDone() } }),
            LiveStates.Source(states: { [weak recorder] in recorder?.states ?? [:] }, expire: { [weak recorder] in if $0 == .ready { recorder?.putSummaryOff() } })
        ])
        var services = NoServices.make()
        (services.states, services.claude) = (states, claude)
        services.recorder = recorder
        (self.claude, self.recorder, self.services) = (claude, recorder, services)
    }

    func start() {
        claude.start()
        recorder.begin()
    }

    func stop() {
        claude.stop()
        recorder.end()
    }
}
