import Foundation
import IthildinKit
import RecorderCore

/// Turns sound into text and text into a summary.
protocol TextEngines: Sendable {
    /// Whether this model can work here. Asked for every recording, because the owner may choose another one at any time.
    func canTranscribe(with model: SpeechModel) -> Bool
    /// The languages of a model that has to be told, as identifiers of locales. Empty for the others.
    func languages(of model: SpeechModel) async -> [String]
    /// Brings what this model needs. `progress`, from 0 to 100, is only told when something is missing.
    func prepare(_ model: SpeechModel, progress: @escaping @Sendable (Int) -> Void) async throws
    /// `progress`: which stage it is and how far, from 0 to 100.
    func transcribe(_ folder: URL, tracks: [String], with choice: SpeechChoice, progress: @escaping SpeechProgress) async throws -> Speech
    func summarize(_ lines: [String], progress: @escaping SpeechProgress) async throws -> String
    /// The program that listens for the hints. Its model has to be here already. `isBeside`: a transcript is being written too.
    func liveSpeech(isBeside: Bool) async throws -> LiveSpeech.Launch
    /// Downloads what makes the hints quicker. True when `liveSpeech` has another answer now.
    func bringQuickEar() async throws -> Bool
    /// Waits a moment for what has been told to stop. For the end of the app.
    func settle()
}

extension TextEngines {
    func liveSpeech(isBeside: Bool) async throws -> LiveSpeech.Launch { throw SpeechProblem.notHere }
    func bringQuickEar() async throws -> Bool { false }
}

/// All models work on this Mac, nothing of a meeting leaves it.
struct LocalEngines: TextEngines {
    var files: ModelFiles
    var server: URL?
    var helper: GigaSpeech.Helper?

    init(models: ModelLocator, server: URL?, helper: GigaSpeech.Helper?, mayDownload: Bool) {
        files = ModelFiles(models: models, mayDownload: mayDownload)
        (self.server, self.helper) = (server, helper)
    }

    /// Text that goes to the model in one piece. More does not fit.
    private static let mostCharacters = 24_000

    private func engine(_ model: SpeechModel) -> any SpeechEngine {
        switch model {
        case .whisper: WhisperSpeech(files: files)
        case .giga: GigaSpeech(files: files, helper: helper)
        case .apple: AppleSpeech(mayDownload: files.mayDownload)
        }
    }

    func canTranscribe(with model: SpeechModel) -> Bool { engine(model).isAvailable }

    func languages(of model: SpeechModel) async -> [String] { model == .apple ? await AppleSpeech.languages() : [] }

    func prepare(_ model: SpeechModel, progress: @escaping @Sendable (Int) -> Void) async throws { try await engine(model).prepare(progress) }

    func transcribe(_ folder: URL, tracks: [String], with choice: SpeechChoice, progress: @escaping SpeechProgress) async throws -> Speech {
        let tracks = tracks.map { SpeechTrack(url: folder.appendingPathComponent($0), speaker: $0 == SessionNaming.micTrack ? .me : .others) }
        return try await engine(choice.model).transcribe(tracks, language: choice.language, progress: progress)
    }

    func liveSpeech(isBeside: Bool) async throws -> LiveSpeech.Launch { try await GigaSpeech(files: files, helper: helper).live(isBeside: isBeside) }

    func bringQuickEar() async throws -> Bool { try await GigaSpeech(files: files, helper: helper).bringQuickEar() }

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

    func settle() {
        // One limit for all of them together: the app is quitting.
        let deadline = DispatchTime.now() + 3
        SpeechModel.allCases.forEach { engine($0).settle(until: deadline) }
    }

    /// Next to the app, or in the folder of the package for a build from there.
    static func bundledServer(_ app: URL?) -> URL? {
        guard let app = app?.resolvingSymlinksInPath() else { return nil }
        let places = [app.deletingLastPathComponent().appendingPathComponent("llama-server"), package(of: app)?.appendingPathComponent("Vendor/bin/llama-server")]
        return places.compactMap(\.self).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// `swift build` puts it next to the app as well. What belongs to it stays where it is in the package.
    static func bundledHelper(_ app: URL?) -> GigaSpeech.Helper? {
        guard let app = app?.resolvingSymlinksInPath() else { return nil }
        let files = FileManager.default, folder = app.deletingLastPathComponent(), program = folder.appendingPathComponent("ithildin-speech")
        let places = [folder.deletingLastPathComponent(), package(of: app)].compactMap { $0?.appendingPathComponent("Resources/gigaam_v4.onnx") }
        guard files.isExecutableFile(atPath: program.path), let features = places.first(where: { files.fileExists(atPath: $0.path) }) else { return nil }
        return GigaSpeech.Helper(program: program, features: features)
    }

    private static func package(of app: URL) -> URL? {
        app.path.range(of: "/.build/").map { URL(fileURLWithPath: String(app.path[..<$0.lowerBound])) }
    }
}
