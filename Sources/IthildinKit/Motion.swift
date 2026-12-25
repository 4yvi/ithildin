/// How the contour lives while a state is on the notch.
public enum Motion: String, Codable, Sendable {
    /// Dark, only the notch itself.
    case idle
    /// Work in progress: the chosen work effect runs along the light.
    case run
    /// Waiting for an answer.
    case blink
    /// Something has settled.
    case calm
    /// A recording is on.
    case breath
}

public enum Lang: String, Codable, Sendable {
    case en, ru
}
