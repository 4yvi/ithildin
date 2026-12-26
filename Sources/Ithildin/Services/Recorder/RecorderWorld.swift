import AppKit
import Foundation
import IthildinKit
import RecorderCore

/// A meeting of the calendar.
struct CurrentMeeting: Equatable, Sendable {
    /// The same as the one of its `DayEvent`.
    var id: String
    var title: String
}

/// Whoever knows the calendar. The recorder only wants to know what a call is about.
@MainActor
protocol MeetingLookup: AnyObject {
    /// The meeting that is on, or the one a call at this moment is most likely for. Nil when there is none.
    func currentMeeting(at date: Date) -> CurrentMeeting?
}

/// What the recorder has to remember that is not a setting.
struct RecorderMemory: Codable, Equatable {
    /// The owner has let this app do the work of Meeting Reporter.
    var hasTakenOver = false
    var hasImported = false
    var importHasFailed = false
}

/// Everything around the recorder: files, sound, other programs, time. Tests put something of their own in its place.
@MainActor
struct RecorderWorld {
    /// The file for `RecorderMemory`.
    var memory: URL
    var usualFolder: URL
    /// A debug run records only inside of this folder.
    var onlyInside: URL?
    var signals: any CallSignalling
    var makeSound: () -> any SoundRecording
    var access: SoundAccess
    var engines: any TextEngines
    var readOldSettings: () -> MeetingReporterImport
    /// Somebody has recorded here before, or it cannot be told.
    var hasPredecessor: () -> Bool
    var isOldAppRunning: () -> Bool
    /// Calls back whenever a program starts or quits, as long as the answer is kept.
    var watchPrograms: (@escaping @MainActor () -> Void) -> AnyObject?
    var now: () -> Date = { Date() }
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    static func live(home: HomeFolder) -> RecorderWorld {
        let files = FileManager.default, support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let movies = files.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MeetingReporter", isDirectory: true)
        let isDebug = home.isOverridden, id = MeetingReporterImport.bundleID
        func isRunning() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
        return RecorderWorld(
            memory: home.url.appendingPathComponent("recorder.json"),
            usualFolder: isDebug ? home.url.appendingPathComponent("Recordings", isDirectory: true) : movies,
            onlyInside: isDebug ? home.url : nil,
            signals: CallSignals(), makeSound: { SoundRecorder() }, access: .real,
            engines: LocalEngines(
                models: ModelLocator(
                    own: home.url.appendingPathComponent("models", isDirectory: true),
                    others: [support.appendingPathComponent("MeetingReporter/models", isDirectory: true)]
                ),
                server: LocalEngines.bundledServer(Bundle.main.executableURL), mayDownload: !isDebug
            ),
            readOldSettings: { isDebug ? .absent : .read(UserDefaults.standard.persistentDomain(forName: id)) },
            hasPredecessor: {
                isDebug || isRunning() || UserDefaults.standard.persistentDomain(forName: id) != nil || files.fileExists(atPath: movies.path)
            },
            isOldAppRunning: isRunning,
            // Not the notifications of the workspace: they keep silent about programs without an icon in the Dock.
            watchPrograms: { changed in
                NSWorkspace.shared.observe(\.runningApplications) { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { changed() } } }
            }
        )
    }
}
