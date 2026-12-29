/// What turns the sound of a meeting into text. As they stand in the settings.
public enum SpeechModel: String, CaseIterable, Codable, Sendable {
    case whisper, giga, apple

    /// Its name, the same in every language.
    public var title: String {
        switch self {
        case .whisper: "Whisper"
        case .giga: "GigaAM"
        case .apple: "Apple"
        }
    }
}

/// What the owner has chosen for a transcript.
public struct SpeechChoice: Equatable, Sendable {
    public var model: SpeechModel
    /// The identifier of a locale, for a model that does not hear the language by itself. Empty for the language of the system.
    public var language: String

    public init(model: SpeechModel = .whisper, language: String = "") { (self.model, self.language) = (model, language) }
}
