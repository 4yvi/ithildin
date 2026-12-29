import Foundation
import IthildinKit

/// One of the transcripts of a recording.
public struct TranscriptVersion: Equatable, Sendable {
    /// Nil when the first one does not say it, or names a model nobody knows here.
    public var model: SpeechModel?
    /// `transcript.md`. The summary is made from it.
    public var isFirst: Bool

    public init(model: SpeechModel?, isFirst: Bool) { (self.model, self.isFirst) = (model, isFirst) }

    /// As `RecordingText.file(by:)` wants it.
    public var author: SpeechModel? { isFirst ? nil : model }
}

/// The wish of the owner for one more transcript. It lies in the folder of the recording from the click until the text is
/// there, so whatever ends in between can be seen later.
public struct AnotherRequest: Codable, Equatable, Sendable {
    public var model: SpeechModel
    /// Why nothing came of it. Nil: it was cut off.
    public var error: String?

    public init(model: SpeechModel, error: String? = nil) { (self.model, self.error) = (model, error) }

    public static let fileName = "transcript-request.json"
}

/// How far that is.
public struct AnotherStatus: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case waiting
        /// Both from 0 to 100.
        case downloading(Int), transcribing(Int)
        /// Why, if that is known.
        case stopped(String?)
    }

    public var model: SpeechModel
    public var stage: Stage

    public init(model: SpeechModel, stage: Stage) { (self.model, self.stage) = (model, stage) }

    public var isActive: Bool { if case .stopped = stage { false } else { true } }
}

/// Why the sound does not do for another transcript.
public enum SoundGap: Equatable, Sendable {
    case deleted
    /// One side of the call is no longer there.
    case partial
    case nothing
}

extension SessionStore {
    public static func transcriptFile(by model: SpeechModel?) -> String { model.map { "transcript.\($0.rawValue).md" } ?? transcriptFile }

    /// The first one, then the others.
    public static func versions(in folder: URL) -> [TranscriptVersion] {
        let first = hasText(transcriptFile, in: folder) ? [TranscriptVersion(model: firstModel(in: folder), isFirst: true)] : []
        return first + SpeechModel.allCases.filter { hasText(transcriptFile(by: $0), in: folder) }.map { TranscriptVersion(model: $0, isFirst: false) }
    }

    private static func firstModel(in folder: URL) -> SpeechModel? {
        text(transcriptFile, in: folder, limit: 8192).flatMap { TranscriptMerger.model(of: $0.text) }
    }

    public static func request(in folder: URL) -> AnotherRequest? {
        guard let found = text(AnotherRequest.fileName, in: folder, limit: 65_536), found.isWhole else { return nil }
        return try? JSONDecoder().decode(AnotherRequest.self, from: Data(found.text.utf8))
    }

    public static func write(_ request: AnotherRequest, in folder: URL) throws {
        try JSONEncoder().encode(request).write(to: folder.appendingPathComponent(AnotherRequest.fileName), options: .atomic)
    }

    public static func removeRequest(in folder: URL) { unlink(folder.appendingPathComponent(AnotherRequest.fileName).path) }

    /// Nil when all that was recorded is still there. A side that has never been heard leaves a file too, only an empty one.
    public static func soundGap(in folder: URL) -> SoundGap? {
        guard let manifest = manifest(in: folder) else { return .nothing }
        if manifest.audioDeletedAt != nil { return .deleted }
        let sizes = RetentionPolicy.audioFiles.filter(manifest.tracks.contains).map { size(of: $0, in: folder) }
        guard sizes.contains(where: { ($0 ?? 0) >= SessionScanner.minTrackBytes }) else { return .nothing }
        return sizes.contains(nil) ? .partial : nil
    }
}

extension TranscriptMerger {
    /// Which model has written a transcript: it stands last in the list below the title.
    static func model(of text: String) -> SpeechModel? {
        let lines = text.components(separatedBy: "\n").dropFirst().drop { !$0.hasPrefix("- ") }
        guard let id = lines.prefix(while: { $0.hasPrefix("- ") }).last?.dropFirst(2).lowercased() else { return nil }
        return SpeechModel.allCases.first { id.hasPrefix($0.rawValue) }
    }
}
