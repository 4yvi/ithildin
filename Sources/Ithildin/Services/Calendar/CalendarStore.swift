import CalendarCore
import Foundation
import IthildinKit
import SyncCore

struct CalendarInfo: Equatable, Sendable {
    var id: String
    var title: String
    /// The name of the account.
    var account = ""
    /// An account of a company, as far as the system can tell.
    var isWork = false
    var isWritable = true

    var label: String { account.isEmpty ? title : "\(title) (\(account))" }
}

/// All the calendars of this Mac. Everything but `access` and `requestAccess` is called on `queue` only.
protocol CalendarStore: EventStoring, Sendable {
    var queue: DispatchQueue { get }
    var access: AccessState { get }
    /// May show the question of the system, so only a click leads here.
    func requestAccess(_ done: @escaping @MainActor () -> Void)
    func calendars() -> [CalendarInfo]
    /// Calls back on the main thread whenever anybody has changed anything.
    @MainActor func watch(_ onChange: @escaping @MainActor () -> Void)
}

enum CalendarStores {
    /// With a home of its own the app has nothing to do with the real calendars: EventKit is not even started.
    static func current(home: HomeFolder) -> any CalendarStore {
        home.isOverridden ? MadeUpCalendars(file: home.url.appendingPathComponent("calendars.json")) : EventKitStore()
    }
}
