import AppKit
import CalendarCore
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
    /// Whether the meeting this call belongs to still goes on.
    func isMeetingOn(of call: OngoingCall, at date: Date) -> Bool
}

/// Everything around the recorder: files, sound, other programs, time. Tests put something of their own in its place.
@MainActor
struct RecorderWorld {
    var memory: ServiceMemory
    var usualFolder: URL
    /// A debug run records only inside of this folder.
    var onlyInside: URL?
    var signals: any CallSignalling
    /// The tap hears what is recorded.
    var makeSound: (SoundTap) -> any SoundRecording
    var access: SoundAccess
    var engines: any TextEngines
    /// Somebody has recorded here before, or it cannot be told.
    var hasPredecessor: () -> Bool
    var isOldAppRunning: () -> Bool
    /// Its settings as they are right now.
    var oldSettings: () -> MeetingReporterImport = { .absent }
    /// Bytes on the disk of this folder. Nil when it cannot be told.
    var freeSpace: (URL) -> Int64? = RecorderWorld.freeSpace
    /// Remembers which recordings have been found too old.
    var dueLog: URL
    var now: () -> Date = { Date() }
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Opens the folder of a file in the Finder with the file selected.
    var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    /// Opens a sound in QuickTime Player. The program of the owner for sound is often Music, which would add the recording
    /// to its library.
    var play: (URL) -> Void = { file in
        let workspace = NSWorkspace.shared
        guard let player = workspace.urlForApplication(withBundleIdentifier: "com.apple.QuickTimePlayerX") else {
            return workspace.activateFileViewerSelecting([file])
        }
        workspace.open([file], withApplicationAt: player, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        }
    }

    static func live(home: HomeFolder, programs: OtherPrograms) -> RecorderWorld {
        let files = FileManager.default, support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let movies = files.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MeetingReporter", isDirectory: true)
        let isDebug = home.isOverridden, memory = ServiceMemory(home: home)
        return RecorderWorld(
            memory: memory,
            usualFolder: isDebug ? home.url.appendingPathComponent("Recordings", isDirectory: true) : movies,
            onlyInside: isDebug ? home.url : nil,
            signals: CallSignals(), makeSound: { SoundRecorder(tap: $0) }, access: .real,
            engines: LocalEngines(
                models: ModelLocator(
                    own: home.url.appendingPathComponent("models", isDirectory: true),
                    others: [support.appendingPathComponent("MeetingReporter/models", isDirectory: true)]
                ),
                server: LocalEngines.bundledServer(Bundle.main.executableURL),
                helper: LocalEngines.bundledHelper(Bundle.main.executableURL), mayDownload: !isDebug
            ),
            hasPredecessor: {
                memory.hasDomain(.meetingReporter) || programs.isRunning(.meetingReporter) || programs.isInstalled(.meetingReporter)
                    || files.fileExists(atPath: movies.path)
            },
            isOldAppRunning: { programs.isRunning(.meetingReporter) },
            oldSettings: { memory.oldRecorderSettings() },
            dueLog: home.url.appendingPathComponent("recordings-due.v1.json")
        )
    }

    /// What the system can make free by itself counts too. Other disks do not know that number.
    nonisolated static func freeSpace(_ folder: URL) -> Int64? {
        var place = folder.standardizedFileURL
        while place.path != "/" && !FileManager.default.fileExists(atPath: place.path) { place.deleteLastPathComponent() }
        // A new one, because an address keeps what it has been told.
        place = URL(fileURLWithPath: place.path)
        guard let facts = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        else { return nil }
        let free = max(facts.volumeAvailableCapacityForImportantUsage ?? 0, Int64(facts.volumeAvailableCapacity ?? 0))
        return free > 0 || facts.volumeAvailableCapacity != nil ? free : nil
    }
}

extension CalendarService: MeetingLookup {
    func currentMeeting(at date: Date) -> CurrentMeeting? { meeting(at: date).map { CurrentMeeting(id: $0.id, title: $0.title) } }
    func isMeetingOn(of call: OngoingCall, at date: Date) -> Bool { hasMeeting(of: call, at: date) }
}
