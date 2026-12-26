import Darwin
import Foundation

/// Deletes the sound of old recordings that have been written down. The texts and the manifest stay.
public enum RetentionCleaner {
    /// Recordings whose sound is older than the owner wants. Changes nothing.
    public static func due(root: URL, retentionDays: Int, now: Date) -> [URL] {
        if retentionDays <= 0 { return [] }
        var folders: [String: URL] = [:]
        let sessions = SessionStore.sessionFolders(in: root).map { folder -> RetentionSession in
            folders[folder.lastPathComponent] = folder
            let manifest = SessionStore.manifest(in: folder)
            return RetentionSession(
                name: folder.lastPathComponent, endedAt: manifest?.endedAt, status: SessionStore.status(in: folder)?.state,
                hasManifest: manifest != nil, audioDeleted: manifest?.audioDeletedAt != nil
            )
        }
        return RetentionPolicy.sessionsToClean(sessions, retentionDays: retentionDays, now: now).compactMap { folders[$0] }
            // Whatever the status says, the sound is all there is without a transcript.
            .filter { SessionStore.hasText(SessionStore.transcriptFile, in: $0) }
    }

    /// Deletes what an earlier look, written down in `log`, has found due too. Returns the number of bytes freed.
    @discardableResult
    public static func run(root: URL, retentionDays: Int, now: Date, log file: URL) -> Int64 {
        let due = due(root: root, retentionDays: retentionDays, now: now)
        var log = DueLog.read(file)
        let old = log
        let confirmed = Set(log.confirm(due.map(\.lastPathComponent), in: root.path, now: now))
        if log != old {
            do { try log.write(to: file) } catch { return 0 }
        }
        var freed: Int64 = 0
        for folder in due where confirmed.contains(folder.lastPathComponent) {
            guard var manifest = SessionStore.manifest(in: folder) else { continue }
            let result = delete(RetentionPolicy.audioFiles.filter(manifest.tracks.contains), in: folder)
            freed += result.freed
            guard result.isComplete else { continue }
            manifest.audioDeletedAt = now
            try? SessionStore.write(manifest, in: folder)
        }
        return freed
    }

    /// Works inside the opened folder, so that nothing swapped for a link in the meantime can lead anywhere else.
    private static func delete(_ files: [String], in folder: URL) -> (freed: Int64, isComplete: Bool) {
        let place = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard place >= 0 else { return (0, false) }
        defer { close(place) }
        var freed: Int64 = 0, isComplete = true
        for file in files {
            var info = stat()
            if fstatat(place, file, &info, AT_SYMLINK_NOFOLLOW) != 0 { continue }
            if info.st_mode & S_IFMT == S_IFREG && unlinkat(place, file, 0) == 0 {
                freed += Int64(info.st_size)
            } else {
                isComplete = false
            }
        }
        return (freed, isComplete)
    }
}
