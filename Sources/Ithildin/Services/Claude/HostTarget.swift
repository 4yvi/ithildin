import AppKit
import ClaudeCore

/// A program with windows that runs now.
struct RunningProgram: Equatable, Sendable {
    /// Its bundle identifier.
    var id: String?
    /// Where it lies. Nil for a bare executable.
    var url: URL?

    init(id: String?, url: URL?) { (self.id, self.url) = (id, url) }
    init(_ app: NSRunningApplication) { self.init(id: app.bundleIdentifier, url: app.bundleURL) }

    /// Any copy of the program, when there are several.
    static func named(_ id: String) -> RunningProgram? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map { RunningProgram($0) }
    }
}

/// What "Open" of a session brings to the front.
struct HostTarget: Equatable {
    /// The only program known to find a tab by the process in it, since 0.7.0. An older one just comes to the front.
    static let narsil = "io.github.4yvi.Narsil"

    var app: URL
    /// Asks the program for the tab of the session.
    var link: URL?

    /// The copy the session runs in goes first. Under tmux it is not among the parents, there the name has to do.
    init?(_ session: ClaudeSession, around: (Int32) -> RunningProgram?, named: (String) -> RunningProgram?) {
        let parent = session.pid.flatMap(around)
        guard let program = parent?.url == nil ? session.host.flatMap(named) : parent, let app = program.url else { return nil }
        self.app = app
        if program.id == Self.narsil, let pid = session.pid { link = URL(string: "narsil://tab?pid=\(pid)") }
    }

    @MainActor
    func open() {
        // An app that is not in front may not push another one there by `activate`. Opening it again is allowed.
        guard let link else {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        // Given to this very copy: Narsil does not declare the scheme, so that no web page can use it.
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { @Sendable [app] _, error in
            if error != nil { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
        }
    }
}
