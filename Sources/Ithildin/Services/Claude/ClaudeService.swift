import AppKit
import ClaudeCore
import NotchCore

/// Claude Code as its hooks tell about it. A permission is given only by `answer`, that is by a click. Everything else that
/// ends a request ends it without a decision.
@MainActor
final class ClaudeService: ClaudeProviding {
    var onChange: () -> Void = {}
    /// Whether a request that comes now would be seen. Nothing is held for a notch that is not there.
    var canShow: () -> Bool = { false }
    private(set) var hookStatus = HookStatus.notInstalled
    var sessions: [ClaudeSession] { tracker.sessions }

    private let places: ClaudePlaces
    private var tracker = SessionTracker()
    private var server: HookServer?
    /// Tells when a Claude Code quits without a word, however it happens.
    private var watchers: [Int32: any DispatchSourceProcess] = [:]

    init(places: ClaudePlaces) {
        self.places = places
        readHookStatus()
    }

    func start() {
        // An update of the app brings its helper along.
        if hookStatus != .notInstalled { attempt("update the helper") { try places.installHelper() } }
        let server = HookServer(folder: places.home) { [weak self] message in
            // Not a task: messages have to come in their order.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(message) } }
        }
        attempt("listen to Claude Code") {
            try server.start()
            self.server = server
        }
    }

    func stop() {
        server?.stop()
        server = nil
        watchers.values.forEach { $0.cancel() }
        watchers = [:]
    }

    private func attempt(_ what: String, _ action: () throws -> Void) {
        do { try action() } catch { NSLog("Ithildin cannot %@: %@", what, error.localizedDescription) }
    }

    // MARK: - Events

    private func receive(_ message: HookServer.Message) {
        change {
            switch message {
            case .event(let envelope, let request):
                let outcome = tracker.apply(envelope, request: request, canShow: canShow(), now: Date())
                if let request {
                    if outcome.isHeld { server?.hold(request) } else { server?.drop(request) }
                }
                drop(outcome.released)
            case .closed(let request, let wasHeld):
                tracker.close(request: request, wasHeld: wasHeld, now: Date())
            case .lost(let session):
                tracker.answerLost(session: session, now: Date())
            }
        }
    }

    private func change(_ edit: () -> Void) {
        let before = tracker.sessions
        edit()
        watchPrograms()
        if tracker.sessions != before { onChange() }
    }

    private func drop(_ requests: [String]) { requests.forEach { server?.drop($0) } }

    /// Called whenever the notch may have gone or been switched off.
    func visibilityChanged() {
        if canShow() || !tracker.sessions.contains(where: { $0.request != nil }) { return }
        change { drop(tracker.releaseAll(now: Date())) }
    }

    private func watchPrograms() {
        let pids = tracker.pids
        for pid in watchers.keys where !pids.contains(pid) { watchers.removeValue(forKey: pid)?.cancel() }
        for pid in pids where watchers[pid] == nil {
            let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            watcher.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.hasQuit(pid) } }
            watchers[pid] = watcher
            watcher.resume()
            // It may have been too late to watch.
            if kill(pid, 0) != 0 && errno == ESRCH { DispatchQueue.main.async { [weak self] in self?.hasQuit(pid) } }
        }
    }

    private func hasQuit(_ pid: Int32) { change { drop(tracker.quit(pid: pid)) } }

    // MARK: - What the owner does

    func answer(_ decision: PermissionDecision, request: String) {
        change {
            if let text = tracker.answer(decision, request: request, now: Date()) { server?.answer(request, text) }
        }
    }

    /// Brings the program with the session to the front. Which of its windows it was, the hooks do not say.
    func openHost(session: String) {
        let host = tracker.sessions.first { $0.id == session }?.host
        if let host, let app = NSRunningApplication.runningApplications(withBundleIdentifier: host).first, let url = app.bundleURL {
            // An app that is not in front may not push another one there by `activate`. Opening it again is allowed.
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        change { tracker.settle(session, now: Date()) }
    }

    /// The good news have been on the notch for long enough.
    func forgetDone() { change { tracker.settle(now: Date()) } }

    /// The states with the moment the latest session has come to each.
    var states: [StateID: Date] {
        var states: [StateID: Date] = [:]
        for session in tracker.sessions {
            let id = ContentBuilder.state(of: session.status)
            if id != .idle { states[id] = max(states[id] ?? .distantPast, session.updatedAt) }
        }
        return states
    }

    // MARK: - Hooks

    func connect() throws -> URL? { try changeHooks(remove: false) }
    func disconnect() throws -> URL? { try changeHooks(remove: true) }

    private func changeHooks(remove: Bool) throws -> URL? {
        defer {
            readHookStatus()
            onChange()
        }
        // The helper comes first, the settings must not name what is not there.
        if !remove { try places.installHelper() }
        return try HooksInstaller.apply(at: places.settings, command: places.command, remove: remove)
    }

    /// Others write to the same file, so it is read again whenever the settings are opened.
    func readHookStatus() { hookStatus = HooksInstaller.status(try? Data(contentsOf: places.settings), command: places.command) }
}
