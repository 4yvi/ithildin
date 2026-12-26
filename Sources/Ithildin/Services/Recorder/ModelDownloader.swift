import Foundation
import RecorderCore

/// Brings a model from its author when it is needed for the first time.
enum ModelDownloader {
    enum Problem: LocalizedError {
        case missing, incomplete, http(Int)

        var errorDescription: String? {
            switch self {
            case .missing: "The model is not on this Mac"
            case .incomplete: "The model has not come complete"
            case .http(let code): "The model cannot be downloaded (HTTP \(code))"
            }
        }
    }

    private final class Progress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let spec: ModelSpec, report: @Sendable (Int) -> Void
        private var observation: NSKeyValueObservation?

        init(_ spec: ModelSpec, _ report: @escaping @Sendable (Int) -> Void) { (self.spec, self.report) = (spec, report) }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [spec, report] task, _ in
                let all = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : spec.approxBytes
                report(Int(min(100, task.countOfBytesReceived * 100 / max(1, all))))
            }
        }
    }

    /// `progress` goes from 0 to 100.
    static func download(_ spec: ModelSpec, to folder: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> URL {
        let files = FileManager.default, target = folder.appendingPathComponent(spec.fileName)
        let (file, answer) = try await URLSession.shared.download(from: spec.url, delegate: Progress(spec, progress))
        defer { try? files.removeItem(at: file) }
        if let answer = answer as? HTTPURLResponse, answer.statusCode != 200 { throw Problem.http(answer.statusCode) }
        let size = (try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard ModelCatalog.looksComplete(actualBytes: size, spec: spec) else { throw Problem.incomplete }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // One of ours that was cut off.
        try? files.removeItem(at: target)
        try files.moveItem(at: file, to: target)
        return target
    }
}
