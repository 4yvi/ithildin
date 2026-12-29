import Darwin
import Foundation
import SpeechCore

/// One run of `ithildin-speech`. It holds the other end of a pipe from this app and leaves when that closes, so it does not
/// outlive the app, a crash included.
final class SpeechHelper: @unchecked Sendable {
    enum Problem: LocalizedError {
        /// With the last thing it has said.
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let why): "The transcript has failed" + (why.isEmpty ? "" : ": " + why)
            }
        }
    }

    /// Whatever runs right now.
    private static let work = DispatchGroup()
    /// One that does not listen is ended after this.
    private static let patience = 1.0
    /// Of what it says besides the reports only the end is kept.
    private static let longestComplaint = 4000

    private let process = Process(), lifeline = Pipe(), output = Pipe(), complaints = Pipe()
    private let lock = NSLock()
    private var isStopped = false

    var processIdentifier: Int32 { process.processIdentifier }

    init(_ program: URL, arguments: [String]) {
        process.executableURL = program
        process.arguments = arguments
        process.environment = [
            // Pieces of speech have many lengths. Without this the system keeps the memory of each for the next one.
            "MallocLargeCache": "0", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()
        ]
        process.qualityOfService = .utility
        (process.standardInput, process.standardOutput, process.standardError) = (lifeline, output, complaints)
    }

    /// Everything it has reported, once it has said that this is all. When the task is cancelled the process is ended, and
    /// this returns when it is gone.
    func reports(progress: @escaping @Sendable (Int) -> Void) async throws -> [SpeechReport] {
        try await withTaskCancellationHandler {
            // Not a task: it would hold one of the few threads all tasks share.
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async(group: Self.work) { continuation.resume(with: Result { try self.run(progress) }) }
            }
        } onCancel: {
            stop()
        }
    }

    private func run(_ progress: (Int) -> Void) throws -> [SpeechReport] {
        try lock.withLock {
            if isStopped { throw CancellationError() }
            try process.run()
        }
        let complaint = Complaint(), said = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: said) { [complaints] in
            while let data = try? complaints.fileHandleForReading.read(upToCount: 4096), !data.isEmpty { complaint.add(data) }
        }
        var reader = SpeechReportReader(), reports: [SpeechReport] = [], problem: (any Error)?
        do {
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                for report in try reader.read(data) {
                    if case .progress(let percent) = report { progress(percent) } else { reports.append(report) }
                }
            }
        } catch {
            problem = error
            stop()
        }
        process.waitUntilExit()
        said.wait()
        if problem == nil && reader.isDone && process.terminationReason == .exit && process.terminationStatus == 0 { return reports }
        if problem == nil && lock.withLock({ isStopped }) { throw CancellationError() }
        throw Problem.failed(complaint.lastLine)
    }

    /// Does not wait for it.
    private func stop() {
        lock.withLock {
            isStopped = true
            guard process.isRunning else { return }
            process.terminate()
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.patience) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Waits until those that have been told to stop are gone. For the end of the app.
    static func settle(until deadline: DispatchTime) { _ = work.wait(timeout: deadline) }

    private final class Complaint: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func add(_ more: Data) { lock.withLock { data = Data((data + more).suffix(SpeechHelper.longestComplaint)) } }

        var lastLine: String {
            let text = lock.withLock { String(bytes: data, encoding: .utf8) ?? "" }
            return String((text.split(whereSeparator: \.isNewline).last ?? "").prefix(300))
        }
    }
}
