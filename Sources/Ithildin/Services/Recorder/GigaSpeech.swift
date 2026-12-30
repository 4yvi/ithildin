import Foundation
import NaturalLanguage
import RecorderCore
import SpeechCore

/// GigaAM in a program of its own, `ithildin-speech`. It hears Russian and English and never makes up phrases.
struct GigaSpeech: SpeechEngine {
    var files: ModelFiles
    /// Nil when this build does not have it.
    var helper: Helper?

    /// The program and what belongs to it, not to the model.
    struct Helper: Sendable {
        var program: URL
        /// The graph that turns samples into mel features.
        var features: URL
    }

    var isAvailable: Bool { helper != nil }

    func prepare(_ progress: @escaping @Sendable (Int) -> Void) async throws { _ = try await files.urls(ModelCatalog.giga, progress) }

    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech {
        let (helper, parts) = try await ready()
        progress(.transcribing, 0)
        let arguments = SpeechArguments(files: parts, tracks: tracks.map(\.url.path))
        let run = SpeechHelper(helper.program, arguments: arguments.words)
        let reports = try await run.reports { progress(.transcribing, $0) }
        let segments: [TranscriptSegment] = try reports.compactMap { report in
            guard case .phrase(let track, let start, let end, let text, _) = report else { return nil }
            guard tracks.indices.contains(track) else { throw SpeechHelper.Problem.failed("") }
            return TranscriptSegment(start: start, end: end, text: text, speaker: tracks[track].speaker)
        }
        return Speech(model: ModelCatalog.gigaID, segments: segments, language: Self.language(of: segments))
    }

    /// For the hints, with the same files. `isBeside`: a recording is being written down at the same time.
    func live(isBeside: Bool) async throws -> LiveSpeech.Launch {
        let (helper, parts) = try await ready()
        // Whatever is wrong with that one, the hints work without it.
        let quick = try? await files.present([ModelCatalog.quickEar])
        return LiveSpeech.Launch(program: helper.program, files: parts, quick: quick?[ModelCatalog.quickEar.id]?.path, isBeside: isBeside)
    }

    /// The hints work without it too, only later. True when it has come just now.
    func bringQuickEar() async throws -> Bool {
        guard isAvailable, files.mayDownload, try await files.present([ModelCatalog.quickEar]) == nil else { return false }
        _ = try await files.urls([ModelCatalog.quickEar], { _ in })
        return true
    }

    private func ready() async throws -> (helper: Helper, files: [SpeechArguments.Part: String]) {
        guard let helper else { throw SpeechProblem.notHere }
        guard let model = try await files.present(ModelCatalog.giga) else { throw SpeechProblem.notDownloaded(nil) }
        var parts: [SpeechArguments.Part: String] = [.features: helper.features.path]
        for (part, spec) in Self.parts { parts[part] = model[spec.id]?.path }
        return (helper, parts)
    }

    func settle(until deadline: DispatchTime) { SpeechHelper.settle(until: deadline) }

    private static let parts: [SpeechArguments.Part: ModelSpec] = [
        .encoder: ModelCatalog.gigaEncoder, .decoder: ModelCatalog.gigaDecoder, .joint: ModelCatalog.gigaJoint,
        .vocabulary: ModelCatalog.gigaVocabulary, .detector: ModelCatalog.gigaVAD
    ]

    /// The model does not tell. It knows two languages, so it is one of them.
    static func language(of segments: [TranscriptSegment]) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.russian, .english]
        recognizer.processString(String(segments.map(\.text).joined(separator: " ").prefix(20_000)))
        return recognizer.dominantLanguage?.rawValue
    }
}
