import Foundation

/// Direction of a mirror. `p2c` = personal calendar -> corporate calendar (details hidden),
/// `c2p` = corporate calendar -> personal calendar (full copy).
public enum Direction: String, Codable, Sendable {
    case personalToCorp = "p2c"
    case corpToPersonal = "c2p"
}

/// An event as read from a calendar store.
public struct CalendarEvent: Equatable, Sendable {
    public var id: String
    /// Stable key of one occurrence (recurring events are handled per occurrence).
    public var key: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var url: URL?
    public var isBusy: Bool
    public var isDeclined: Bool
    public var isCancelled: Bool
    /// Only to be shown. It is never copied.
    public var attendees: Int?
    /// It repeats, or is one changed occurrence of what repeats.
    public var isRecurring: Bool

    public init(id: String, key: String, title: String, start: Date, end: Date,
                isAllDay: Bool = false, location: String? = nil, notes: String? = nil,
                url: URL? = nil, isBusy: Bool = true, isDeclined: Bool = false,
                isCancelled: Bool = false, attendees: Int? = nil, isRecurring: Bool = false) {
        self.id = id
        self.key = key
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.url = url
        self.isBusy = isBusy
        self.isDeclined = isDeclined
        self.isCancelled = isCancelled
        self.attendees = attendees
        self.isRecurring = isRecurring
    }

    /// A copy made by the sync, not an event of its own.
    public var isMirror: Bool { Marker.contains(notes) }
}

/// Content of an event to create or update.
public struct EventDraft: Equatable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var url: URL?
    public var isBusy: Bool

    public init(title: String, start: Date, end: Date, isAllDay: Bool,
                location: String? = nil, notes: String? = nil, url: URL? = nil, isBusy: Bool = true) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.url = url
        self.isBusy = isBusy
    }
}

/// Abstraction over the calendar database (EventKit in the app, in-memory in tests).
public protocol EventStoring {
    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent]
    func create(_ draft: EventDraft, in calendarID: String) throws -> String
    /// Both read the event anew and throw `NotOurs` when `MirrorCheck` does not find the expected copy.
    func update(id: String, with draft: EventDraft, expecting: MirrorReference) throws
    func delete(id: String, expecting: MirrorReference) throws
}

public struct SyncSettings: Equatable, Sendable {
    public var personalToCorp = true
    public var corpToPersonal = true
    public var skipAllDay = true
    public var skipFree = true
    /// Title of the block created in the corporate calendar.
    public var blockTitle = "Busy"
    /// Personal events whose title contains one of these words are never mirrored.
    public var excludeKeywords: [String] = []
    public var daysBack = 7
    public var daysForward = 31
    /// Safety net: one run may not delete more events than this without being allowed to.
    public var maxDeletesPerRun = 25
    /// The same for what it creates and updates.
    public var maxChangesPerRun = 25
    /// So many events may disappear ahead at once, even when they are most of the calendar.
    public var usualLosses = 5

    public init() {}
}

public struct DirectionReport: Equatable, Sendable {
    public var created = 0
    public var updated = 0
    public var deleted = 0
    public var skipped = 0
    /// Copies left alone: changed by the owner, or of unknown origin. They are deleted by `remove` only.
    public var strays = 0
    public init() {}
    public var changes: Int { created + updated + deleted }

    /// What the calendar has refused has not been done after all.
    mutating func take(back refused: DirectionReport) {
        created -= refused.created
        updated -= refused.updated
        deleted -= refused.deleted
        skipped += refused.changes
    }
}

/// What one run has done, or would do.
public struct PassReport: Equatable, Sendable {
    public var personalToCorp = DirectionReport()
    public var corpToPersonal = DirectionReport()
    public var dryRun = false
    /// The number of exactly these changes. An answer of the owner is good for them only.
    public var plan = ""
    /// The copies that are left alone.
    public var left: [SyncCopy] = []
    public init() {}
    public var changes: Int { personalToCorp.changes + corpToPersonal.changes }

    subscript(direction: Direction) -> DirectionReport {
        get { direction == .personalToCorp ? personalToCorp : corpToPersonal }
        set { if direction == .personalToCorp { personalToCorp = newValue } else { corpToPersonal = newValue } }
    }

    /// Both directions together.
    public var total: SyncReport {
        SyncReport(
            added: personalToCorp.created + corpToPersonal.created, changed: personalToCorp.updated + corpToPersonal.updated,
            removed: personalToCorp.deleted + corpToPersonal.deleted, strays: personalToCorp.strays + corpToPersonal.strays
        )
    }
}

public enum SyncError: Error, Equatable {
    case notConfigured
    case sameCalendar
}

/// Nothing has been written. The owner has to agree to exactly this plan first.
public struct Held: Error, Equatable {
    public var report: PassReport
    public var reason: HoldReason
    /// What has been agreed to for this plan before.
    public var agreed: [HoldReason] = []

    /// The owner says yes to this question, and to no other.
    public var consent: SyncEngine.Consent { SyncEngine.Consent(report.plan, to: agreed + [reason]) }
}
