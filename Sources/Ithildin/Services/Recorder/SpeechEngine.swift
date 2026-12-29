import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// One side of a call as a file.
struct SpeechTrack: Sendable {
    var url: URL
    var speaker: Speaker
}

/// What a model has understood.
struct Speech: Sendable {
    /// Its name for the head of the transcript.
    var model: String
    var segments: [TranscriptSegment] = []
    var language: String?
    /// In silence the model makes up phrases, the known ones have to be taken out.
    var hasInventions = false
}

typealias SpeechProgress = @Sendable (TranscriptionState, Int) -> Void

/// One way to turn sound into text. `LocalEngines` picks it by the choice of the owner.
protocol SpeechEngine: Sendable {
    /// False when this build or this Mac does not have it. Recordings wait then.
    var isAvailable: Bool { get }
    /// Reads the tracks one after another; when the task is cancelled it stops soon. `language`: as in `SpeechChoice`, a
    /// model that hears the language by itself passes over it. `progress`: first `.downloadingModel` if something has to be
    /// brought, then `.transcribing`, each from 0 to 100 over all tracks.
    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech
    /// Waits a moment for what has been told to stop. For the end of the app.
    func settle()
}

extension SpeechEngine {
    func settle() {}
}

/// Something the owner can help with, in his language.
enum SpeechProblem: LocalizedError, Equatable {
    /// Both with the identifier of a locale.
    case unknownLanguage(String), missingLanguage(String)
    case notHere

    func text(_ lang: Lang) -> String {
        switch self {
        case .unknownLanguage(let id): Formatters(lang).appleDoesNotKnow(id)
        case .missingLanguage(let id): Formatters(lang).languageIsMissing(id)
        case .notHere: Phrase.gigaNotReady(lang)
        }
    }

    var errorDescription: String? { text(.en) }
}

/// The model files on this Mac. What is missing is brought.
struct ModelFiles: Sendable {
    var models: ModelLocator
    /// Off in a debug run: it must not bring gigabytes.
    var mayDownload: Bool

    func url(_ spec: ModelSpec, _ progress: @escaping SpeechProgress) async throws -> URL {
        let models = models
        if let url = try await Background.run({ try models.url(for: spec, isCancelled: $0) }) { return url }
        guard mayDownload else { throw ModelDownloader.Problem.missing }
        return try await ModelDownloader.download(spec, to: models.own) { progress(.downloadingModel, $0) }
    }
}
