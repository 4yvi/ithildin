import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// What the services have to remember between the starts besides the settings: which parts have been taken over, and that
/// the settings of the old programs have been read. In the defaults, or in a file of its own under `ITHILDIN_HOME`.
@MainActor
final class ServiceMemory {
    enum Mark: String {
        case syncIsOurs = "takeover.sync"
        case calMirrorWasRead = "migration.sync.v1"
        case recorderIsOurs = "takeover.recorder"
        case meetingReporterWasRead = "migration.recorder.v1"
        /// Its settings are there, but could not be understood. No sound is deleted on a guess.
        case meetingReporterWasUnreadable = "migration.recorder.unreadable"
    }

    private let home: HomeFolder, defaults: UserDefaults
    private var file: URL { home.url.appendingPathComponent("services.v1.json") }

    init(home: HomeFolder, defaults: UserDefaults = .standard) {
        self.home = home
        self.defaults = defaults
    }

    func has(_ mark: Mark) -> Bool { home.isOverridden ? marks[mark.rawValue] == true : defaults.bool(forKey: mark.rawValue) }

    func set(_ mark: Mark) {
        guard home.isOverridden else { return defaults.set(true, forKey: mark.rawValue) }
        var marks = marks
        marks[mark.rawValue] = true
        do {
            try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
            try JSONEncoder().encode(marks).write(to: file, options: .atomic)
        } catch {
            NSLog("Ithildin cannot remember %@: %@", mark.rawValue, error.localizedDescription)
        }
    }

    /// Whether another program has left its settings on this Mac. Yes, when it must not be looked at.
    func hasDomain(_ program: OtherPrograms.Program) -> Bool { home.isOverridden || defaults.persistentDomain(forName: program.rawValue) != nil }

    /// The same for Meeting Reporter.
    func migratedRecorder(_ settings: Settings, domain: String = OtherPrograms.Program.meetingReporter.rawValue) -> Settings? {
        if home.isOverridden || has(.meetingReporterWasRead) { return nil }
        set(.meetingReporterWasRead)
        var new = settings
        switch MeetingReporterImport.read(defaults.persistentDomain(forName: domain)) {
        case .absent: return nil
        case .unreadable:
            set(.meetingReporterWasUnreadable)
            new.keepAudioDays = 0
        case .found(let old):
            (new.offersToRecord, new.writesSummary, new.keepAudioDays) = (old.suggestOnCall, old.summarize, old.retentionDays)
            new.recordingsFolder = old.recordingsFolder?.path ?? ""
        }
        return new
    }

    private var marks: [String: Bool] { (try? JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: file))) ?? [:] }

    /// Once, at the first start. With a home of its own the app never looks at the settings of other programs.
    /// - Returns: nil when there is nothing to change.
    func migrated(
        _ settings: Settings, domain: String = OtherPrograms.Program.calMirror.rawValue,
        isRussian: Bool = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false
    ) -> Settings? {
        if home.isOverridden || has(.calMirrorWasRead) { return nil }
        set(.calMirrorWasRead)
        // Calendars that have been chosen here already are not to be replaced.
        guard settings.personalCalendarID.isEmpty, settings.workCalendarID.isEmpty,
              let kept = defaults.persistentDomain(forName: domain), !kept.isEmpty else { return nil }
        var new = settings
        Migration.calMirror(kept, isRussian: isRussian, into: &new)
        return new
    }
}
