import Foundation
import HintCore
import Synchronization

/// One Claude Code that takes a message at a time and keeps running. It remembers what it was asked before.
@MainActor
final class ClaudeProcess {
    enum Ending: Equatable {
        case done(ClaudeResult)
        case refused(ClaudeRefusal)
        /// Not in time. What it says later would be taken for the next answer, so it is of no use any more.
        case silent
        /// With the last thing it has said.
        case gone(String)
    }

    struct Patience {
        /// Until the first words. Nil: only the whole counts.
        var words: Duration?
        var whole: Duration
    }

    /// All that run now, those on their way out too. The list of sessions leaves them out.
    nonisolated static var running: Set<Int32> { known.withLock { $0 } }
    private nonisolated static let known = Mutex<Set<Int32>>([])

    private struct Turn {
        var number: Int
        var continuation: CheckedContinuation<Ending, Never>
        var onText: (String) -> Void
        var hasText = false
    }

    /// Outlives the one who has started the process.
    @MainActor private final class Name { var number: Int32 = 0 }

    private var child: ChildProcess?
    private var turn: Turn?, count = 0
    private var end: Ending?
    /// It has left by itself while nobody asked it anything.
    var onGone: () -> Void = {}
    /// Every answer, to count what it has cost.
    var onResult: (ClaudeResult) -> Void = { _ in }
    private var limit: (isReached: Bool, resetsAt: Date?)?

    init(_ launch: ChildProcess.Launch) throws {
        let name = Name()
        // From the thread of the child to the main one, in the order they come.
        let child = try ChildProcess(launch) { [weak self] line in
            guard let event = ClaudeEvent(line: line), event != .other else { return }
            DispatchQueue.main.async { self?.take(event) }
        } onEnd: { [weak self] end in
            DispatchQueue.main.async {
                _ = Self.known.withLock { $0.remove(name.number) }
                self?.hasLeft(end.lastLine)
            }
        }
        self.child = child
        name.number = child.identifier
        _ = Self.known.withLock { $0.insert(child.identifier) }
    }

    var identifier: Int32 { child?.identifier ?? 0 }
    var isUsable: Bool { end == nil }

    /// Only one at a time. `onText` gets the pieces of the answer while it is written.
    func ask(_ message: String, patience: Patience, onText: @escaping (String) -> Void = { _ in }) async -> Ending {
        if let end { return end }
        guard turn == nil, let line = Self.line(message) else { return .gone("asked in the middle of an answer") }
        count += 1
        let number = count
        let timers = [patience.words.map { timer(number, $0, isForWords: true) }, timer(number, patience.whole, isForWords: false)].compactMap(\.self)
        defer { timers.forEach { $0.cancel() } }
        return await withCheckedContinuation { continuation in
            turn = Turn(number: number, continuation: continuation, onText: onText)
            if child?.write(line) != true { finish(.gone("it does not listen"), isLast: true) }
        }
    }

    /// Whoever waits for an answer is told at once, the process has a moment to leave.
    func stop() {
        finish(.gone(""), isLast: true)
        child?.stop()
    }

    /// For the end of the app.
    func stopNow() {
        finish(.gone(""), isLast: true)
        child?.stopNow()
    }

    private static func line(_ message: String) -> Data? {
        struct Line: Encodable {
            struct Message: Encodable { var role = "user", content: String }
            var type = "user", message: Message
        }
        return (try? JSONEncoder().encode(Line(message: .init(content: message)))).map { $0 + Data("\n".utf8) }
    }

    private func take(_ event: ClaudeEvent) {
        switch event {
        case .ready(let tools, let servers):
            // It was asked to have none. One that has them anyway gets nothing to read.
            if tools + servers > 0 {
                finish(.gone("it has tools"), isLast: true)
                child?.stopNow()
            }
        case .text(let text):
            turn?.hasText = true
            turn?.onText(text)
        case .limit(let isReached, let resetsAt): limit = (isReached, resetsAt)
        case .retry(let error, let status, let resetsAt):
            if let refusal = ClaudeRefusal(retry: error, status: status, resetsAt: resetsAt ?? limit?.resetsAt) { finish(.refused(refusal), isLast: true) }
        case .result(let result):
            onResult(result)
            finish(result.isError ? .refused(ClaudeRefusal(result, limit: limit)) : .done(result))
        case .other: break
        }
    }

    private func hasLeft(_ complaint: String) {
        let isNews = end == nil && turn == nil
        finish(.gone(complaint), isLast: true)
        if isNews { onGone() }
    }

    private func timer(_ number: Int, _ time: Duration, isForWords: Bool) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled, let self, let turn, turn.number == number, !(isForWords && turn.hasText) else { return }
            finish(.silent, isLast: true)
        }
    }

    private func finish(_ ending: Ending, isLast: Bool = false) {
        if isLast && end == nil { end = ending }
        guard let turn else { return }
        self.turn = nil
        turn.continuation.resume(returning: ending)
    }
}
