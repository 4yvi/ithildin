import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import NotchCore
import RecorderCore
import SyncCore

// What the notch and the settings ask their data from. Real services and the demo both answer to these. Everyone calls
// `onChange` when its answers have become different, `IslandModel` sets it.

@MainActor
protocol Provider: AnyObject {
    var onChange: () -> Void { get set }
}

@MainActor
protocol ClaudeProviding: Provider {
    var sessions: [ClaudeSession] { get }
    var hookStatus: HookStatus { get }
    func answer(_ decision: PermissionDecision, session: String)
    func openHost(session: String)
}

@MainActor
protocol CalendarProviding: Provider {
    var access: AccessState { get }
    /// 0 is today. In any order, without events that last all day.
    func events(dayOffset: Int) -> [DayEvent]
    func requestAccess()
}

@MainActor
protocol RecorderProviding: Provider {
    var phase: RecorderPhase { get }
    /// The event of today the call belongs to, once a call is on.
    var eventID: String? { get }
    /// The newest first.
    var recent: [RecordingRow] { get }
    func start()
    func stop()
    func declineOffer()
    func keepRecording()
    func openSummary(_ id: String)
    /// The summary is not wanted now.
    func putSummaryOff()
}

@MainActor
protocol SyncProviding: Provider {
    var state: SyncState { get }
    /// What the last pass has changed.
    var lastReport: SyncReport? { get }
    var personalName: String { get }
    var workName: String { get }
    func syncNow(dryRun: Bool)
    func removeAllMirrors()
}

@MainActor
protocol CountryProviding: Provider {
    var state: CountryState { get }
}

/// Which states are on, the newest first. The real one works them out of the other providers.
@MainActor
protocol StateProviding: Provider {
    var active: [StateID] { get }
    /// The time in the zone and the calendar the day is counted in.
    var now: Date { get }
    var calendar: Calendar { get }
    /// Called every second while anything on the screen counts time.
    func secondPassed()
    /// Outside of the app: a browser.
    func open(_ link: URL)
}

@MainActor
struct Services {
    var states: any StateProviding
    var claude: any ClaudeProviding
    var calendar: any CalendarProviding
    var recorder: any RecorderProviding
    var sync: any SyncProviding
    var country: any CountryProviding

    var all: [any Provider] { [states, claude, calendar, recorder, sync, country] }
}
