/// What the calendar sync is doing.
public enum SyncState: Equatable, Sendable {
    case standby(reason: String)
    case notConfigured, noAccess, paused, idle
    case running(done: Int, total: Int)
    /// A pass would do more than it may without a click.
    case blocked(SyncReport)
    case failed(String)
}

/// What a pass has changed.
public struct SyncReport: Equatable, Sendable {
    public var added, changed, removed: Int

    public init(added: Int = 0, changed: Int = 0, removed: Int = 0) {
        self.added = added
        self.changed = changed
        self.removed = removed
    }

    public var isEmpty: Bool { added + changed + removed == 0 }
}
