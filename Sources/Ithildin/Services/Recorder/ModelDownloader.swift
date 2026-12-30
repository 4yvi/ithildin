import Foundation
import RecorderCore

/// Brings a model from its author when it is needed for the first time.
enum ModelDownloader {
    enum Problem: LocalizedError {
        case missing, incomplete, wrong, wrongPlace, http(Int)

        var errorDescription: String? {
            switch self {
            case .missing: "The model is not on this Mac"
            case .incomplete: "The model has not come complete"
            case .wrong: "What has come is not the model that was asked for"
            case .wrongPlace: "The model is offered from an unknown place"
            case .http(let code): "The model cannot be downloaded (HTTP \(code))"
            }
        }
    }

    private final class Progress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let spec: ModelSpec, report: @Sendable (Int) -> Void
        private var observation: NSKeyValueObservation?

        init(_ spec: ModelSpec, _ report: @escaping @Sendable (Int) -> Void) { (self.spec, self.report) = (spec, report) }

        /// Nil ends the way there.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { ModelCatalog.mayLoad(from: request.url) ? request : nil }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [spec, report] task, _ in
                let all = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : spec.packed?.bytes ?? spec.bytes
                report(Int(min(100, task.countOfBytesReceived * 100 / max(1, all))))
            }
        }
    }

    /// `progress` goes from 0 to 100.
    static func download(_ spec: ModelSpec, to folder: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> URL {
        let files = FileManager.default, target = folder.appendingPathComponent(spec.fileName)
        guard ModelCatalog.mayLoad(from: spec.url) else { throw Problem.wrongPlace }
        // Nothing of it is kept: no cookies and no copy in a cache.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (file, answer) = try await session.download(from: spec.url, delegate: Progress(spec, progress))
        defer { try? files.removeItem(at: file) }
        if let answer = answer as? HTTPURLResponse, answer.statusCode != 200 {
            throw (300..<400).contains(answer.statusCode) ? Problem.wrongPlace : Problem.http(answer.statusCode)
        }
        let size = (try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size == spec.packed?.bytes ?? spec.bytes else { throw Problem.incomplete }
        guard try await sum(of: file) == spec.packed?.sha256 ?? spec.sha256 else { throw Problem.wrong }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if spec.packed != nil {
            let whole = folder.appendingPathComponent(".\(spec.fileName).new")
            defer { try? files.removeItem(at: whole) }
            try await Background.run { try Gunzip.unpack(file, to: whole, most: spec.bytes, isCancelled: $0) }
            guard try await sum(of: whole) == spec.sha256 else { throw Problem.wrong }
            try? files.removeItem(at: target)
            try files.moveItem(at: whole, to: target)
            return target
        }
        // One of ours that was cut off.
        try? files.removeItem(at: target)
        try files.moveItem(at: file, to: target)
        return target
    }

    private static func sum(of file: URL) async throws -> String { try await Background.run { try ModelLocator.sha256(of: file, isCancelled: $0) } }
}

enum Background {
    /// Ends at once when the task is cancelled. Work that does not listen to that goes on by itself, and nobody waits for it.
    static func whileWanted(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let (end, tell) = AsyncThrowingStream<Void, any Error>.makeStream()
        let task = Task {
            do {
                try await work()
                tell.finish()
            } catch { tell.finish(throwing: error) }
        }
        try await withTaskCancellationHandler { for try await _ in end {} } onCancel: {
            task.cancel()
            tell.finish()
        }
        try Task.checkCancellation()
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isOn = false
        var isSet: Bool { lock.withLock { isOn } }
        func set() { lock.withLock { isOn = true } }
    }

    /// Long work that is not a task: it would hold one of the few threads all tasks share. It has to ask now and then whether
    /// it is still wanted.
    static func run<Value: Sendable>(_ work: @escaping @Sendable (_ isCancelled: () -> Bool) throws -> Value) async throws -> Value {
        let flag = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async { continuation.resume(with: Result { try work { flag.isSet } }) }
            }
        } onCancel: {
            flag.set()
        }
    }
}
