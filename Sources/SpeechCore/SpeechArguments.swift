/// What the helper is started with: `--encoder <file> … <track>…`, or `--live` instead of the tracks.
public struct SpeechArguments: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case encoder, decoder, joint, vocabulary, detector, features
    }

    /// Paths. All parts are needed.
    public var files: [Part: String]
    public var tracks: [String]

    /// The sound comes through the standard input, see `LiveFrame`.
    public var isLive = false
    /// For the encoder. Nil: as many as are good for a whole recording.
    public var threads: Int?

    public init(files: [Part: String], tracks: [String]) { (self.files, self.tracks) = (files, tracks) }

    public init(live files: [Part: String], threads: Int) { (self.files, tracks, isLive, self.threads) = (files, [], true, threads) }

    /// Nil when something is missing or unknown.
    public init?(_ words: some Sequence<String>) {
        (files, tracks) = ([:], [])
        var words = Array(words)[...]
        while let word = words.popFirst() {
            if !word.hasPrefix("--") {
                tracks.append(word)
            } else if word == "--live" {
                isLive = true
            } else if word == "--threads", let number = words.popFirst().flatMap({ Int($0) }), 1...16 ~= number {
                threads = number
            } else if let part = Part(rawValue: String(word.dropFirst(2))), let path = words.popFirst() {
                files[part] = path
            } else {
                return nil
            }
        }
        if files.count < Part.allCases.count || tracks.isEmpty != isLive { return nil }
    }

    public var words: [String] {
        Part.allCases.flatMap { part in files[part].map { ["--" + part.rawValue, $0] } ?? [] }
            + (threads.map { ["--threads", String($0)] } ?? []) + (isLive ? ["--live"] : []) + tracks
    }
}
