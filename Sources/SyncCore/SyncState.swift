/// What the calendar sync is doing.
public enum SyncState: Equatable, Sendable {
    case standby(reason: String)
    case notConfigured, noAccess, paused, idle
    case running(done: Int, total: Int)
    /// A pass would do more than it may without a click.
    case blocked(SyncReport, because: HoldReason = .large)
    case failed(String)
}

/// Why a pass waits for a click.
public enum HoldReason: Equatable, Sendable {
    /// More than usual at once.
    case large
    /// The calendar the events come from has suddenly lost all or most of them.
    case sourcesGone
    /// The copies made by the last pass are not there any more.
    case copiesGone
    /// So many copies are there, but without their marks. Agreeing leaves them as they are: more would only be made in vain.
    case marksLost(Int)
    /// The first pass would do something else than has been shown.
    case notShown
}

/// What a pass has changed.
public struct SyncReport: Equatable, Sendable {
    public var added, changed, removed: Int
    /// Marked copies changed by the owner, or without an origin. A pass leaves them alone.
    public var strays: Int

    public init(added: Int = 0, changed: Int = 0, removed: Int = 0, strays: Int = 0) {
        self.added = added
        self.changed = changed
        self.removed = removed
        self.strays = strays
    }

    public var isEmpty: Bool { added + changed + removed == 0 }
}
