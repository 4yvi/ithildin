/// Whether the owner has let the app read the calendars.
public enum AccessState: String, Codable, Sendable {
    case unknown, denied, granted
}
