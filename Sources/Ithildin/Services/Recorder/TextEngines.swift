import Foundation
import IthildinKit
import RecorderCore

/// Turns sound into text and text into a summary.
protocol TextEngines: Sendable {
    /// Whether this model can work here. Asked for every recording, because the owner may choose another one at any time.
    func canTranscribe(with model: SpeechModel) -> Bool
    /// The languages of a model that has to be told, as identifiers of locales. Empty for the others.
    func languages(of model: SpeechModel) async -> [String]
    /// `progress`: which stage it is and how far, from 0 to 100.
    func transcribe(_ folder: URL, tracks: [String], with choice: SpeechChoice, progress: @escaping SpeechProgress) async throws -> Speech
    func summarize(_ lines: [String], progress: @escaping SpeechProgress) async throws -> String
    /// Waits a moment for what has been told to stop. For the end of the app.
    func settle()
}

/// All models work on this Mac, nothing of a meeting leaves it.
struct LocalEngines: TextEngines {
    var files: ModelFiles
    var server: URL?

    init(models: ModelLocator, server: URL?, mayDownload: Bool) {
        files = ModelFiles(models: models, mayDownload: mayDownload)
        self.server = server
    }

    /// Text that goes to the model in one piece. More does not fit.
    private static let mostCharacters = 24_000

    private func engine(_ model: SpeechModel) -> any SpeechEngine {
        switch model {
        case .whisper: WhisperSpeech(files: files)
        case .giga: GigaSpeech()
        case .apple: AppleSpeech(mayDownload: files.mayDownload)
        }
    }

    func canTranscribe(with model: SpeechModel) -> Bool { engine(model).isAvailable }

    func languages(of model: SpeechModel) async -> [String] { model == .apple ? await AppleSpeech.languages() : [] }

    func transcribe(_ folder: URL, tracks: [String], with choice: SpeechChoice, progress: @escaping SpeechProgress) async throws -> Speech {
        let tracks = tracks.map { SpeechTrack(url: folder.appendingPathComponent($0), speaker: $0 == SessionNaming.micTrack ? .me : .others) }
        return try await engine(choice.model).transcribe(tracks, language: choice.language, progress: progress)
    }

    func summarize(_ lines: [String], progress: @escaping SpeechProgress) async throws -> String {
        guard let binary = server else { throw LlamaServer.Problem.missing }
        let model = try await files.url(ModelCatalog.summarizer, progress)
        try Task.checkCancellation()
        progress(.summarizing, 0)
        let server = try await LlamaServer.ready { try LlamaServer(binary: binary, model: model) }
        defer { server.end() }
        let text = lines.joined(separator: "\n")
        if text.count <= Self.mostCharacters {
            return try await server.complete(system: SummaryPrompt.system, user: SummaryPrompt.single(transcript: text), maxTokens: 2000)
        }
        let chunks = TranscriptChunker.chunk(lines)
        var notes: [String] = []
        for (index, chunk) in chunks.enumerated() {
            let question = SummaryPrompt.chunk(chunk, index: index + 1, total: chunks.count)
            notes.append(try await server.complete(system: SummaryPrompt.system, user: question, maxTokens: 1200))
            progress(.summarizing, TranscriptChunker.summaryProgress(done: index + 1, total: chunks.count + 1))
        }
        return try await server.complete(system: SummaryPrompt.system, user: SummaryPrompt.merge(notes: notes), maxTokens: 2000)
    }

    func settle() { SpeechModel.allCases.forEach { engine($0).settle() } }

    /// Next to the app, or in the folder of the package for a build from there.
    static func bundledServer(_ app: URL?) -> URL? {
        guard let app = app?.resolvingSymlinksInPath() else { return nil }
        var places = [app.deletingLastPathComponent().appendingPathComponent("llama-server")]
        if let end = app.path.range(of: "/.build/") {
            places.append(URL(fileURLWithPath: String(app.path[..<end.lowerBound])).appendingPathComponent("Vendor/bin/llama-server"))
        }
        return places.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
