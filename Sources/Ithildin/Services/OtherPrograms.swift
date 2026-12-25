import AppKit

/// The programs this one takes the place of. They are only looked at, never stopped.
@MainActor
final class OtherPrograms {
    enum Program: String, CaseIterable, Sendable {
        case calMirror = "io.github.calmirror.CalMirror"
        case flagSentry = "io.github.4yvi.FlagSentry"
        case meetingReporter = "io.github.meetingreporter.MeetingReporter"

        var name: String {
            switch self {
            case .calMirror: "CalMirror"
            case .flagSentry: "FlagSentry"
            case .meetingReporter: "Meeting Reporter"
            }
        }
    }

    /// Asks the system anew every time, from any thread.
    let isRunning: @Sendable (Program) -> Bool
    /// It is on this Mac, running or not.
    let isInstalled: (Program) -> Bool
    /// One of them has been started or has quit.
    var onChange: () -> Void = {}
    private var running: Set<Program> = []
    private var watch: NSKeyValueObservation?

    init(isRunning: @escaping @Sendable (Program) -> Bool, isInstalled: @escaping (Program) -> Bool) {
        self.isRunning = isRunning
        self.isInstalled = isInstalled
    }

    static func live() -> OtherPrograms {
        OtherPrograms(
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.rawValue).isEmpty },
            isInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.rawValue) != nil }
        )
    }

    func start() {
        look()
        // The notifications of the workspace say nothing about programs that live in the menu bar, and all of these do.
        watch = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.look() } }
        }
    }

    func stop() { watch = nil }

    func look() {
        let now = Set(Program.allCases.filter(isRunning))
        if now == running { return }
        running = now
        onChange()
    }
}
