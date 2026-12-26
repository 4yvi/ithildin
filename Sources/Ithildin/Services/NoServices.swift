import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import NotchCore
import RecorderCore
import SyncCore

/// Stands in for the services that are not written yet: knows nothing, does nothing and says so.
@MainActor
final class NoServices {
    var onChange: () -> Void = {}
    let isReady = false
    /// What the owner has allowed can be told without a recorder.
    private let sound: (any SoundPermissionReading)?

    private init(sound: (any SoundPermissionReading)?) { self.sound = sound }

    private final class Country: CountryProviding {
        var onChange: () -> Void = {}
        let isReady = false
        let state = CountryState.unknown
        let otherProgram: String? = nil
    }

    static func make(sound: (any SoundPermissionReading)? = nil) -> Services {
        let none = NoServices(sound: sound)
        return Services(states: none, claude: none, calendar: none, recorder: none, sync: none, country: Country(), login: none)
    }
}

extension NoServices: StateProviding {
    var active: [StateID] { [.idle] }
    var now: Date { Date() }
    var calendar: Calendar { .current }
    func secondPassed() {}
    func open(_ link: URL) {}
}

extension NoServices: ClaudeProviding {
    var sessions: [ClaudeSession] { [] }
    var hookStatus: HookStatus { .notInstalled }
    func answer(_ decision: PermissionDecision, request: String) {}
    func readHookStatus() {}
    func openHost(session: String) {}
    func connect() throws -> URL? { nil }
    func disconnect() throws -> URL? { nil }
}

extension NoServices: CalendarProviding {
    var access: AccessState { .unknown }
    func events(dayOffset: Int) -> [DayEvent] { [] }
    func requestAccess() {}
    func choices(for source: DayEvent.Source) -> [CalendarChoice] { [] }
}

extension NoServices: RecorderProviding {
    var phase: RecorderPhase { .idle }
    var eventID: String? { nil }
    var recent: [RecordingRow] { [] }
    func start() {}
    func stop() {}
    func declineOffer() {}
    func keepRecording() {}
    func openSummary(_ id: String) {}
    func openTranscript(_ id: String) {}
    func transcribe(_ id: String) {}
    func putSummaryOff() {}
    var soundAccess: AccessState { sound?.permissions.state ?? .unknown }
    var lacksOnlyCallAudio: Bool { sound?.permissions.lacksOnlyCallAudio ?? false }
    func requestSoundAccess() {}
    var usualFolder: String { NSHomeDirectory() + "/Movies/MeetingReporter" }
    var recorderTakeover: Takeover? { nil }
    func takeOverRecording() {}
}

extension NoServices: SyncProviding {
    var state: SyncState { .notConfigured }
    var lastReport: SyncReport? { nil }
    var dryRunReport: SyncReport? { nil }
    var mirrored: [SyncCopy]? { nil }
    var otherCount: Int { 0 }
    var leftCopies: [SyncCopy] { [] }
    var problem: String? { nil }
    var personalName: String { "" }
    var workName: String { "" }
    func syncNow(dryRun: Bool) {}
    func findMirrored() {}
    func remove(_ copies: [SyncCopy]) -> Bool { false }
    var removal: Removal? { nil }
    func allowBlocked() {}
    var syncTakeover: Takeover? { nil }
    func takeOverSync() {}
}

extension NoServices: LoginProviding {
    var loginState: LoginState { .off }
    var loginProblem: String? { nil }
    func readLoginState() {}
    func openLoginSettings() {}
    func setLaunchesAtLogin(_ isOn: Bool) {}
}
