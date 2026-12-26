import Foundation

/// Which recordings have been found too old, and when that was first seen. The clock of a Mac may jump: a dead battery or
/// a wrong zone must not make everything old at once. So sound goes only when two looks on different days agree.
public struct DueLog: Codable, Equatable, Sendable {
    static let between: TimeInterval = 20 * 3600

    /// The folder it is about.
    var root = ""
    var seen: [String: Date] = [:]

    public init() {}

    public static func read(_ file: URL) -> DueLog {
        (try? JSONDecoder().decode(DueLog.self, from: Data(contentsOf: file))) ?? DueLog()
    }

    public func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    /// Takes in what is due now and returns what has been so for long enough. Whatever is not due any more is forgotten.
    mutating func confirm(_ due: [String], in root: String, now: Date) -> [String] {
        if root != self.root { self = DueLog() }
        self.root = root
        let before = seen
        // A look from the future was made by a wrong clock.
        seen = Dictionary(due.map { ($0, min(before[$0] ?? now, now)) }) { first, _ in first }
        return due.filter { name in before[name].map { now.timeIntervalSince($0) >= Self.between } ?? false }
    }
}
