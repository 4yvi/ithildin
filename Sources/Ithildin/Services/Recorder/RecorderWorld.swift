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
    /// The meeting that is on. Nil when there is none.
    func currentMeeting(at date: Date) -> CurrentMeeting?
}

/// Everything around the recorder: files, sound, other programs, time. Tests put something of their own in its place.
@MainActor
struct RecorderWorld {
    var memory: ServiceMemory
    var usualFolder: URL
    /// A debug run records only inside of this folder.
    var onlyInside: URL?
    var signals: any CallSignalling
    var makeSound: () -> any SoundRecording
    var access: SoundAccess
    var engines: any TextEngines
    /// Somebody has recorded here before, or it cannot be told.
    var hasPredecessor: () -> Bool
    var isOldAppRunning: () -> Bool
    var now: () -> Date = { Date() }
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    static func live(home: HomeFolder, programs: OtherPrograms) -> RecorderWorld {
        let files = FileManager.default, support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let movies = files.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MeetingReporter", isDirectory: true)
        let isDebug = home.isOverridden, memory = ServiceMemory(home: home)
        return RecorderWorld(
            memory: memory,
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
            hasPredecessor: {
                memory.hasDomain(.meetingReporter) || programs.isRunning(.meetingReporter) || programs.isInstalled(.meetingReporter)
                    || files.fileExists(atPath: movies.path)
            },
            isOldAppRunning: { programs.isRunning(.meetingReporter) }
        )
    }
}

extension CalendarService: MeetingLookup {
    func currentMeeting(at date: Date) -> CurrentMeeting? { meeting(at: date).map { CurrentMeeting(id: $0.id, title: $0.title) } }
}
