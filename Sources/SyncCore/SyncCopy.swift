import Foundation

/// A marked event as the owner sees it before it is removed. Only for the screen: titles are neither kept nor logged.
public struct SyncCopy: Equatable, Sendable, Identifiable {
    /// Why the sync leaves it alone.
    public enum Reason: Sendable {
        /// The owner has changed it. Or it differs from its event and nobody knows why.
        case changed
        /// Its event is not there, and nothing proves that the copy is ours.
        case noOriginal
    }

    public var id: String
    public var title: String
    public var start: Date
    public var isAllDay: Bool
    /// Nil for a copy that is ours and has not been touched.
    public var reason: Reason?
    /// What has people or repeats is not deleted, not even by a click.
    public var isRemovable: Bool
    /// What has been looked at. Removed is only this, in this state.
    public var reference: MirrorReference

    /// Nil when there is no mark in it.
    public init?(event: CalendarEvent, in calendarID: String, reason: Reason? = nil) {
        guard let mark = Marker.parse(event.notes) else { return nil }
        self.init(event: event, reason: reason, reference: MirrorReference(
            direction: mark.direction, hash: mark.hash, calendarID: calendarID, start: event.start, content: Fingerprint(event)
        ))
    }

    init(event: CalendarEvent, reason: Reason?, reference: MirrorReference) {
        (id, title, start, isAllDay) = (event.id, event.title, event.start, event.isAllDay)
        self.reason = reason
        self.reference = reference
        isRemovable = MirrorCheck.isPlain(event)
    }
}
