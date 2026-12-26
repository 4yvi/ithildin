import Foundation

/// The settings of the program that has recorded before.
public enum MeetingReporterImport: Equatable, Sendable {
    /// It has never been here.
    case absent
    /// Something is there, but it cannot be understood. Nothing may be deleted on a guess.
    case unreadable
    case found(RecorderSettings)

    public static let bundleID = "io.github.meetingreporter.MeetingReporter"
    static let key = "settings.v1"

    /// `domain` is everything it keeps in its defaults.
    public static func read(_ domain: [String: Any]?) -> MeetingReporterImport {
        guard let domain else { return .absent }
        // Nothing was changed there: it works with its usual settings.
        guard let value = domain[key] else { return .found(RecorderSettings()) }
        guard let data = value as? Data, let settings = try? JSONDecoder().decode(RecorderSettings.self, from: data),
              RetentionPolicy.choices.contains(settings.retentionDays), settings.recordingsFolder?.isFileURL != false
        else { return .unreadable }
        return .found(settings)
    }
}
