import CalendarCore
import ClaudeCore
import CountryCore
import RecorderCore
import SyncCore

// What the notch and the settings ask their data from. Real services and the demo both answer to these. The lists of
// sessions, events and recordings join in together with the modules that define them.

@MainActor
protocol ClaudeProviding: AnyObject {
    var status: SessionStatus { get }
}

@MainActor
protocol CalendarProviding: AnyObject {
    var access: AccessState { get }
}

@MainActor
protocol RecorderProviding: AnyObject {
    var phase: RecorderPhase { get }
    func start() async
    func stop() async
    func declineOffer()
    func keepRecording()
}

@MainActor
protocol SyncProviding: AnyObject {
    var state: SyncState { get }
    func syncNow(dryRun: Bool)
    func removeAllMirrors()
}

@MainActor
protocol CountryProviding: AnyObject {
    var state: CountryState { get }
}
