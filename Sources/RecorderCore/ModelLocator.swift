import CryptoKit
import Foundation

/// Finds the models on the disk. Those that Meeting Reporter has downloaded are used where they are. A file is read
/// through once to compare its sum, then its size and date are enough.
public struct ModelLocator: Sendable {
    /// The folder new ones go to.
    public let own: URL
    private let others: [URL]

    public init(own: URL, others: [URL]) {
        self.own = own
        self.others = others
    }

    private struct Known: Codable, Equatable {
        var bytes: Int64
        var modified: Date
        var sha256: String
    }

    private var file: URL { own.appendingPathComponent("checked.v1.json") }

    /// Nil when it has to be downloaded first. Reading gigabytes takes seconds: not for the main thread.
    public func url(for spec: ModelSpec, isCancelled: () -> Bool = { false }) throws -> URL? {
        for folder in [own] + others {
            let url = folder.appendingPathComponent(spec.fileName)
            if try isGood(url, spec, isCancelled) { return url }
        }
        return nil
    }

    private func isGood(_ url: URL, _ spec: ModelSpec, _ isCancelled: () -> Bool) throws -> Bool {
        let real = url.resolvingSymlinksInPath()
        guard let facts = try? FileManager.default.attributesOfItem(atPath: real.path), let modified = facts[.modificationDate] as? Date,
              let bytes = (facts[.size] as? NSNumber)?.int64Value, bytes == spec.bytes else { return false }
        var known = (try? JSONDecoder().decode([String: Known].self, from: Data(contentsOf: file))) ?? [:]
        if let entry = known[real.path], entry.bytes == bytes, abs(entry.modified.timeIntervalSince(modified)) < 0.001 {
            return entry.sha256 == spec.sha256
        }
        let sum = try Self.sha256(of: real, isCancelled: isCancelled)
        known[real.path] = Known(bytes: bytes, modified: modified, sha256: sum)
        // Not remembered: it is only read once more next time.
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try? JSONEncoder().encode(known).write(to: file, options: .atomic)
        return sum == spec.sha256
    }

    public static func sha256(of url: URL, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256(), isOver = false
        while !isOver {
            if isCancelled() { throw CancellationError() }
            try autoreleasepool {
                if let data = try handle.read(upToCount: 4 << 20), !data.isEmpty { hash.update(data: data) } else { isOver = true }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
