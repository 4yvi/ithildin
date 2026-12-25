/// The settings the order of the states depends on. The rest of the settings joins them with the settings window.
public struct Settings: Equatable, Sendable {
    public var enabledParts = Set(Part.allCases)
    /// During a meeting nothing is more important than the recording.
    public var quiet = true
    /// The panel opens when the pointer rests on the notch, not only on a click.
    public var opensOnHover = true
    /// The icons hide over a full-screen app.
    public var hidesInFullScreen = true

    public init() {}
}
