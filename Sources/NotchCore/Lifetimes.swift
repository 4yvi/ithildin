import Foundation

/// Good news does not stay for ever. Remembers when a state has come up and tells when it is time for it to go.
public struct Lifetimes: Equatable, Sendable {
    private var since: [StateID: Date] = [:]
    private var isOpen = false
    /// Read in the open panel: gone as soon as it closes.
    private var seen: Set<StateID> = []

    public init() {}

    /// Nil for a state that ends together with its reason.
    public static func seconds(_ id: StateID) -> Double? {
        switch id {
        case .done: 30
        case .ready: 60
        case .also: 10
        case .flag: 8
        case .synced: 4
        default: nil
        }
    }

    /// Call on every change of the states and of the panel. `renewed` starts its time again.
    public mutating func update(active: [StateID], isOpen: Bool, now: Date, renewed: StateID? = nil) {
        since = since.filter { active.contains($0.key) }
        seen.formIntersection(active)
        for id in active where Self.seconds(id) != nil {
            // A summary waits for its answer only in the closed notch, so its minute begins after the panel.
            if since[id] == nil || renewed == id || id == .ready && isOpen != self.isOpen { since[id] = now }
            if renewed == id { seen.remove(id) }
            if id == .done && isOpen { seen.insert(id) }
        }
        self.isOpen = isOpen
    }

    public func expired(now: Date) -> Set<StateID> {
        Set(since.keys.filter { id in deadline(id).map { $0 <= now } ?? false })
    }

    /// When to look again. Nil: no timer is needed.
    public var nextDeadline: Date? { since.keys.compactMap(deadline).min() }

    private func deadline(_ id: StateID) -> Date? {
        guard let start = since[id], let seconds = Self.seconds(id) else { return nil }
        // Nothing disappears from under the eyes.
        if isOpen && (id == .ready || id == .done) { return nil }
        return seen.contains(id) ? start : start.addingTimeInterval(seconds)
    }
}
