import Foundation
import IthildinKit
import NotchCore

/// The real services. A part that has none yet answers through `NoServices`.
@MainActor
final class LiveServices {
    let claude: ClaudeService
    let recorder: RecorderService
    let calendar: CalendarService
    let sync: SyncService
    let country: CountryService
    let programs: OtherPrograms
    let states: LiveStates
    let sounds: SoundService
    let hints: HintService
    /// Nil with a home of its own: a debug run must not get into the list of the system.
    let login: LoginService?
    let services: Services

    /// The settings of the owner. They have to be passed on whenever they change.
    var settings: Settings {
        didSet {
            (calendar.settings, sync.settings, country.settings) = (settings, settings, settings)
            (recorder.settings, sounds.settings, hints.settings) = (settings, settings, settings)
        }
    }

    init(home: HomeFolder, settings: Settings = Settings(), programs: OtherPrograms = .live(), player: any SoundPlaying = NoSound()) {
        let claude = ClaudeService(places: .current(home: home))
        let calendar = CalendarService(store: CalendarStores.current(home: home), settings: settings)
        // With a home of its own the sync makes dry runs only.
        let sync = SyncService(
            calendar: calendar, programs: programs, memory: ServiceMemory(home: home),
            journal: JournalFile(url: home.url.appendingPathComponent("mirrors.v1.json")), settings: settings, mayWrite: !home.isOverridden
        )
        let recorder = RecorderService(world: .live(home: home, programs: programs), settings: settings)
        let country = CountryService(lookup: .current(home: home), programs: programs, settings: settings)
        let hints = HintService(world: .live(home: home), recorder: recorder, settings: settings)
        self.hints = hints
        states = LiveStates(sources: [
            LiveStates.Source(states: { [weak claude] in claude?.states ?? [:] }, expire: { [weak claude] in if $0 == .done { claude?.forgetDone() } }),
            LiveStates.Source(
                states: { [weak calendar] in calendar?.states ?? [:] }, expire: { [weak calendar] in if $0 == .also { calendar?.forgetAnother() } }
            ),
            LiveStates.Source(states: { [weak sync] in sync?.states ?? [:] }, expire: { [weak sync] in if $0 == .synced { sync?.forgetSynced() } }),
            LiveStates.Source(
                states: { [weak recorder] in recorder?.states ?? [:] }, expire: { [weak recorder] in if $0 == .ready { recorder?.putSummaryOff() } }
            ),
            LiveStates.Source(states: { [weak country] in country?.states ?? [:] }, expire: { [weak country] in if $0 == .flag { country?.forgetNews() } }),
            LiveStates.Source(states: { [weak hints] in hints?.states ?? [:] }, expire: { _ in })
        ])
        login = home.isOverridden ? nil : LoginService(memory: ServiceMemory(home: home))
        var services = NoServices.make()
        if let login { services.login = login }
        (services.states, services.claude) = (states, claude)
        (services.calendar, services.sync, services.country) = (calendar, sync, country)
        (services.recorder, services.hints) = (recorder, hints)
        self.recorder = recorder
        (self.claude, self.services) = (claude, services)
        (self.calendar, self.sync, self.country, self.programs, self.settings) = (calendar, sync, country, programs, settings)
        let sounds = SoundService(player: player, settings: settings)
        self.sounds = sounds
        recorder.beforeRecording = { [weak sounds, weak hints] in
            await hints?.beforeRecording()
            await sounds?.beforeRecording()
        }
        recorder.onTranscribing = { [weak hints] in hints?.transcribingChanged() }
        recorder.onAccess = { [weak hints] in hints?.accessChanged() }
        recorder.meetings = calendar
        sounds.onTurn = { [weak self] in self?.lookForSounds() }
        calendar.recording = { [weak recorder] in recorder?.running }
        calendar.call = { [weak recorder] in recorder?.call }
        recorder.onCall = { [weak calendar, weak hints] in
            calendar?.callsChanged()
            hints?.recorderChanged()
        }
        recorder.onMicrophone = { [weak hints] in hints?.recorderChanged() }
        calendar.onStoreChange = { [weak sync] in sync?.calendarsChanged() }
        programs.onChange = { [weak sync, weak country, weak recorder] in
            sync?.programsChanged()
            recorder?.programsChanged()
            country?.onChange()
        }
    }

    /// Something has changed: is there anything to be heard of it?
    func lookForSounds() { sounds.look(occasions, isOnCall: recorder.isOnCall) }

    func start() {
        sounds.start()
        claude.start()
        programs.start()
        calendar.start()
        sync.start()
        country.start()
        recorder.begin()
    }

    func stop() {
        sounds.stop()
        claude.stop()
        recorder.end()
        hints.stop()
        country.stop()
        sync.stop()
        calendar.stop()
        programs.stop()
    }
}
