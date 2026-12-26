import Foundation
import SyncCore

/// The copies the sync knows to be its own, kept between the starts. A file that is gone or broken is an empty journal:
/// then nothing is deleted until the copies have been found next to their events again.
struct JournalFile: Sendable {
    let url: URL

    func load() -> Journal { (try? JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))) ?? Journal() }

    func save(_ journal: Journal) {
        do {
            let files = FileManager.default
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(to: url, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("Ithildin cannot remember the mirrored events: %@", error.localizedDescription)
        }
    }
}
