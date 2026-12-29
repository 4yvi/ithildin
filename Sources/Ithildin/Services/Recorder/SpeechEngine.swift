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
    /// Brings the files it needs before the first transcript. `progress` is only told when something has to be brought.
    func prepare(_ progress: @escaping @Sendable (Int) -> Void) async throws
    /// Reads the tracks one after another; when the task is cancelled it stops soon. `language`: as in `SpeechChoice`, a
    /// model that hears the language by itself passes over it. `progress`: first `.downloadingModel` if something has to be
    /// brought, then `.transcribing`, each from 0 to 100 over all tracks.
    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech
    /// Waits for what has been told to stop, but not longer than this. For the end of the app.
    func settle(until deadline: DispatchTime)
}

extension SpeechEngine {
    func prepare(_ progress: @escaping @Sendable (Int) -> Void) async throws {}
    func settle(until deadline: DispatchTime) {}
}

/// Something the owner can help with, in his language.
enum SpeechProblem: LocalizedError, Equatable {
    /// Both with the identifier of a locale.
    case unknownLanguage(String), missingLanguage(String)
    case notHere
    /// Its files are not on this Mac. Why, nil without a connection. The recording waits.
    case notDownloaded(String?)

    func text(_ lang: Lang) -> String {
        switch self {
        case .unknownLanguage(let id): Formatters(lang).appleDoesNotKnow(id)
        case .missingLanguage(let id): Formatters(lang).languageIsMissing(id)
        case .notHere: Phrase.gigaNotReady(lang)
        case .notDownloaded(let why): SpeechFilesState.failed(why).text(lang)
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

    /// By their `id`. Nil unless all of them are here.
    func present(_ specs: [ModelSpec]) async throws -> [String: URL]? {
        let models = models, found = try await Background.run { isCancelled in try specs.map { try models.url(for: $0, isCancelled: isCancelled) } }
        let here = zip(specs, found).compactMap { spec, url in url.map { (spec.id, $0) } }
        return here.count == specs.count ? Dictionary(uniqueKeysWithValues: here) : nil
    }

    /// Brings those that are missing, one after another. `progress` counts the bytes of all of them, those that are here
    /// already too, so it does not begin anew with every file.
    func urls(
        _ specs: [ModelSpec], _ progress: @escaping @Sendable (Int) -> Void,
        download: @Sendable (ModelSpec, URL, @escaping @Sendable (Int) -> Void) async throws -> URL = ModelDownloader.download
    ) async throws -> [String: URL] {
        let models = models, found = try await Background.run { isCancelled in try specs.map { try models.url(for: $0, isCancelled: isCancelled) } }
        var urls: [String: URL] = [:], here = SetProgress(specs)
        for (spec, url) in zip(specs, found) where url != nil {
            urls[spec.id] = url
            here.done += spec.bytes
        }
        for spec in specs where urls[spec.id] == nil {
            guard mayDownload else { throw ModelDownloader.Problem.missing }
            let now = here
            progress(now.percent(of: spec, 0))
            urls[spec.id] = try await download(spec, models.own) { progress(now.percent(of: spec, $0)) }
            here.done += spec.bytes
        }
        return urls
    }
}

/// How far a set of files is.
struct SetProgress: Sendable {
    let all: Int64
    var done: Int64 = 0

    init(_ specs: [ModelSpec]) { all = max(1, specs.map(\.bytes).reduce(0, +)) }

    /// While so many percent of this one are here.
    func percent(of spec: ModelSpec, _ percent: Int) -> Int { Int((done + spec.bytes * Int64(percent) / 100) * 100 / all) }
}
