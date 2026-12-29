/// What the helper is started with: `--encoder <file> … <track>…`.
public struct SpeechArguments: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case encoder, decoder, joint, vocabulary, detector, features
    }

    /// Paths. All parts are needed.
    public var files: [Part: String]
    public var tracks: [String]

    public init(files: [Part: String], tracks: [String]) { (self.files, self.tracks) = (files, tracks) }

    /// Nil when something is missing or unknown.
    public init?(_ words: some Sequence<String>) {
        (files, tracks) = ([:], [])
        var words = Array(words)[...]
        while let word = words.popFirst() {
            if !word.hasPrefix("--") {
                tracks.append(word)
            } else if let part = Part(rawValue: String(word.dropFirst(2))), let path = words.popFirst() {
                files[part] = path
            } else {
                return nil
            }
        }
        if files.count < Part.allCases.count || tracks.isEmpty { return nil }
    }

    public var words: [String] { Part.allCases.flatMap { part in files[part].map { ["--" + part.rawValue, $0] } ?? [] } + tracks }
}
