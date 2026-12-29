import Darwin
import Foundation
import IthildinKit

/// One finished recording as it lies on the disk.
public struct SessionRow: Equatable, Sendable {
    public var name: String
    public var manifest: RecordingManifest
    public var status: TranscriptionStatus?
    public var hasTranscript: Bool
    public var hasSummary: Bool

    public init(name: String, manifest: RecordingManifest, status: TranscriptionStatus?, hasTranscript: Bool, hasSummary: Bool = false) {
        self.name = name
        self.manifest = manifest
        self.status = status
        self.hasTranscript = hasTranscript
        self.hasSummary = hasSummary
    }
}

/// What can be read about a recording.
public enum RecordingText: String, CaseIterable, Sendable {
    case summary, transcript

    public var file: String { self == .summary ? SessionStore.summaryFile : SessionStore.transcriptFile }

    /// `model`: which of the transcripts, nil for the first one. There is only one summary.
    public func file(by model: SpeechModel?) -> String { self == .summary ? file : SessionStore.transcriptFile(by: model) }
}

/// The files of the recordings. A folder is one of ours when its name is a date, it is a real folder and it has our
/// manifest. Links are never followed out of the folder of the recordings. Every function may be called on any thread.
public enum SessionStore {
    public static let transcriptFile = "transcript.md"
    public static let summaryFile = "summary.md"

    /// The newest first.
    public static func sessionFolders(in root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter(RetentionPolicy.isSessionFolderName).sorted(by: >)
            .map { root.appendingPathComponent($0, isDirectory: true) }.filter(isFolder)
    }

    /// A real folder, not a link to one.
    public static func isFolder(_ url: URL) -> Bool { kind(of: url) == S_IFDIR }

    /// The type of the thing itself, not of what a link leads to.
    private static func kind(of url: URL) -> mode_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    // MARK: - Reading and writing

    public static func manifest(in folder: URL) -> RecordingManifest? {
        (try? Data(contentsOf: folder.appendingPathComponent(SessionNaming.manifest))).flatMap { try? RecordingManifest.decode($0) }
    }

    public static func write(_ manifest: RecordingManifest, in folder: URL) throws {
        try manifest.encoded().write(to: folder.appendingPathComponent(SessionNaming.manifest), options: .atomic)
    }

    public static func status(in folder: URL) -> TranscriptionStatus? {
        (try? Data(contentsOf: folder.appendingPathComponent(TranscriptionStatus.fileName))).flatMap { try? TranscriptionStatus.decode($0) }
    }

    public static func write(_ status: TranscriptionStatus, in folder: URL) {
        try? status.encoded().write(to: folder.appendingPathComponent(TranscriptionStatus.fileName), options: .atomic)
    }

    public static func size(of file: String, in folder: URL) -> Int64? {
        var info = stat()
        let isThere = lstat(folder.appendingPathComponent(file).path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        return isThere ? Int64(info.st_size) : nil
    }

    public static func hasText(_ file: String, in folder: URL) -> Bool { (size(of: file, in: folder) ?? 0) > 0 }

    /// The text of a file, `isWhole` if nothing of it is missing after `limit` bytes. Nil when it cannot be read. Neither the
    /// folder nor the file may be a link, also when somebody changes them at this very moment.
    public static func text(_ file: String, in folder: URL, limit: Int) -> (text: String, isWhole: Bool)? {
        let place = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard place >= 0 else { return nil }
        defer { close(place) }
        // A pipe would let us wait for ever.
        let descriptor = openat(place, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        guard var data = try? handle.read(upToCount: limit + 1) ?? Data() else { return nil }
        let isWhole = data.count <= limit
        if !isWhole {
            // Up to the last whole line.
            data = data.prefix(limit)
            if let end = data.lastIndex(of: 0x0A) { data = data[...end] }
        }
        return (String(decoding: data, as: UTF8.self), isWhole)
    }

    public static func info(for folder: URL) -> SessionInfo {
        let manifest = manifest(in: folder)
        return SessionInfo(
            name: folder.lastPathComponent, endedAt: manifest?.endedAt,
            trackSizes: RetentionPolicy.audioFiles.compactMap { size(of: $0, in: folder) },
            audioDeleted: manifest?.audioDeletedAt != nil, status: status(in: folder)
        )
    }

    /// Finished recordings, the newest first.
    public static func rows(in root: URL) -> [SessionRow] {
        var rows: [SessionRow] = []
        for folder in sessionFolders(in: root) {
            guard let manifest = manifest(in: folder), manifest.endedAt != nil else { continue }
            rows.append(SessionRow(
                name: folder.lastPathComponent, manifest: manifest, status: status(in: folder),
                hasTranscript: hasText(transcriptFile, in: folder), hasSummary: hasText(summaryFile, in: folder)
            ))
        }
        return rows
    }

    // MARK: - A new one

    /// Makes the folder for a recording that begins now.
    public static func create(in root: URL, _ manifest: RecordingManifest) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let existing = Set(try files.contentsOfDirectory(atPath: root.path))
        let name = SessionNaming.uniqueName(SessionNaming.folderName(for: manifest.startedAt), existing: existing)
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try write(manifest, in: folder)
        return folder
    }

    /// Takes back a folder whose recording has not begun. Anything else in it, and the folder with it, stays.
    public static func discard(_ folder: URL) {
        for file in RetentionPolicy.audioFiles + [SessionNaming.manifest] { unlink(folder.appendingPathComponent(file).path) }
        rmdir(folder.path)
    }

    // MARK: - Unfinished ones

    /// A track younger than this may still be written by somebody.
    static let restBeforeClosing: TimeInterval = 15

    /// Recordings that a crash has left without an end get the time of their last sound. Returns their names.
    @discardableResult
    public static func closeUnfinished(in root: URL, except busy: Set<String>, now: Date) -> [String] {
        sessionFolders(in: root).compactMap { folder -> String? in
            guard !busy.contains(folder.lastPathComponent), var manifest = manifest(in: folder), manifest.endedAt == nil else { return nil }
            let times: [Date] = RetentionPolicy.audioFiles.compactMap { file in
                size(of: file, in: folder) == nil ? nil : modified(folder.appendingPathComponent(file))
            }
            let end = times.max() ?? manifest.startedAt
            if now.timeIntervalSince(max(end, manifest.startedAt)) < restBeforeClosing { return nil }
            manifest.endedAt = max(end, manifest.startedAt)
            return (try? write(manifest, in: folder)).map { folder.lastPathComponent }
        }
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
