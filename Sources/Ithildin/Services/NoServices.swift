import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import RecorderCore
import SyncCore

/// Stands in for the services that are not written yet: knows nothing, does nothing and says so.
@MainActor
final class NoServices {
    var onChange: () -> Void = {}
    let isReady = false

    private final class Country: CountryProviding {
        var onChange: () -> Void = {}
        let isReady = false
        let state = CountryState.unknown
        let otherProgram: String? = nil
    }

    static func make() -> Services {
        let none = NoServices()
        return Services(states: none, claude: none, calendar: none, recorder: none, sync: none, country: Country(), hints: NoHints(), login: none)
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
    func wasOpened(_ id: String) {}
    func facts(of id: String) async -> RecordingFacts? { nil }
    func read(_ text: RecordingText, by model: SpeechModel?, of id: String, limit: Int) async -> RecordingContent { .nothing }
    func play(_ side: Speaker, of id: String) -> Bool { false }
    func showInFinder(_ id: String, _ text: RecordingText, by model: SpeechModel?) {}
    func transcribe(_ id: String) {}
    func transcribeAgain(_ id: String, with model: SpeechModel) -> Bool { false }
    func forgetAnother(_ id: String) {}
    func another(of id: String) -> AnotherStatus? { nil }
    func canTranscribe(with model: SpeechModel) -> Bool { false }
    func putSummaryOff() {}
    var soundAccess: AccessState { .unknown }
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

/// Until there is a service behind the hints. Without one the panel does not show them.
@MainActor
final class NoHints: HintProviding {
    var onChange: () -> Void = {}
    let isReady = false
    let hints = HintState()
    let cards: [HintCard] = []
    let projects: [HintProject] = []
    let indexedFiles: Int? = nil
    func setOn(_ isOn: Bool) {}
    func toggleMicrophone() {}
    func ask(_ text: String) {}
    func close(_ id: Int) {}
    func pin(_ id: Int, _ isOn: Bool) {}
    func hover(_ id: Int, _ isOver: Bool) {}
}
