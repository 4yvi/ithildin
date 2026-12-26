import Foundation
import RecorderCore

/// Turns sound into text and text into a summary.
protocol TextEngines: Sendable {
    /// False in a build without whisper.cpp.
    var canTranscribe: Bool { get }
    /// `progress`: which stage it is and how far, from 0 to 100.
    func transcribe(_ folder: URL, tracks: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> Speech
    func summarize(_ lines: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> String
    /// Waits a moment for what has been told to stop. For the end of the app.
    func settle()
}

/// Both models work on this Mac, nothing of a meeting leaves it.
struct LocalEngines: TextEngines {
    var models: ModelLocator
    var server: URL?
    /// Off in a debug run: it must not bring gigabytes.
    var mayDownload: Bool

    var canTranscribe: Bool { WhisperEngine.isAvailable }

    /// Text that goes to the model in one piece. More does not fit.
    private static let mostCharacters = 24_000

    func transcribe(
        _ folder: URL, tracks: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void
    ) async throws -> Speech {
        guard canTranscribe else { throw WhisperEngine.Problem.unavailable }
        let model = try await model(ModelCatalog.whisper, progress)
        // Better without it than not at all.
        let voiceModel = try? await self.model(ModelCatalog.vad, { _, _ in })
        try Task.checkCancellation()
        progress(.transcribing, 0)
        let stop = WhisperEngine.Stop()
        let files = tracks.map { (url: folder.appendingPathComponent($0), speaker: $0 == SessionNaming.micTrack ? Speaker.me : .others) }
        return try await withTaskCancellationHandler {
            // Not a task: it would hold one of the few threads all tasks share.
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result {
                        try WhisperEngine.transcribe(files, model: model, voiceModel: voiceModel, stop: stop) { progress(.transcribing, $0) }
                    })
                }
            }
        } onCancel: {
            stop.set()
        }
    }

    func summarize(_ lines: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> String {
        guard let binary = server else { throw LlamaServer.Problem.missing }
        let model = try await model(ModelCatalog.summarizer, progress)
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

    func settle() { _ = WhisperEngine.work.wait(timeout: .now() + 3) }

    private func model(_ spec: ModelSpec, _ progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> URL {
        let models = models
        if let url = try await Background.run({ try models.url(for: spec, isCancelled: $0) }) { return url }
        guard mayDownload else { throw ModelDownloader.Problem.missing }
        return try await ModelDownloader.download(spec, to: models.own) { progress(.downloadingModel, $0) }
    }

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
