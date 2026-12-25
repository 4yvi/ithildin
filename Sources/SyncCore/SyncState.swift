/// What the calendar sync is doing.
public enum SyncState: Equatable, Sendable {
    case standby(reason: String)
    case notConfigured, noAccess, paused, idle
    case running(done: Int, total: Int)
    case blocked(deletions: Int)
    case failed(String)
}
