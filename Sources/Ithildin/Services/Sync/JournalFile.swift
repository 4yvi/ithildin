import Foundation
import SyncCore

/// The copies the sync knows to be its own, kept between the starts. A file that is gone or broken is an empty journal:
/// then nothing is deleted until the copies have been found next to their events again.
struct JournalFile: Sendable {
    /// Without a journal nobody could tell our copies from those the owner has changed, so nothing is written.
    struct NotSaved: Error {}

    let url: URL

    func load() -> Journal { (try? JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))) ?? Journal() }

    func save(_ journal: Journal) throws {
        do {
            let files = FileManager.default
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(to: url, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("Ithildin cannot remember the mirrored events: %@", error.localizedDescription)
            throw NotSaved()
        }
    }

    /// Runs what changes the calendars. The journal is written once before the first change, to be sure that it can be, and
    /// once after the last one, whatever has happened in between.
    func keep<Answer>(
        beforeWrite check: @escaping () throws -> Void, _ action: (inout Journal, _ beforeWrite: () throws -> Void) throws -> Answer
    ) throws -> Answer {
        let old = load()
        var journal = old, isReady = false
        let result = Result<Answer, any Error> {
            try action(&journal) {
                if !isReady { try save(old) }
                isReady = true
                try check()
            }
        }
        if journal != old { try save(journal) }
        return try result.get()
    }
}
