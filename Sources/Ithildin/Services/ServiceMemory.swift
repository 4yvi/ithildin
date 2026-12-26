import Foundation
import IthildinKit
import NotchCore

/// What the services have to remember between the starts besides the settings: which parts have been taken over, and that
/// the settings of the old programs have been read. In the defaults, or in a file of its own under `ITHILDIN_HOME`.
@MainActor
final class ServiceMemory {
    enum Mark: String {
        case wasStarted = "first.start"
        case syncIsOurs = "takeover.sync"
        /// What the owner has seen at the takeover has been done to the end.
        case firstSyncIsDone = "takeover.sync.done"
        case calMirrorWasRead = "migration.sync.v1"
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

    /// True only once, whatever happens after that.
    func isFirstStart() -> Bool {
        if has(.wasStarted) { return false }
        set(.wasStarted)
        return true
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
