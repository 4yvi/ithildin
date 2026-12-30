import Darwin
import Foundation
import SpeechCore

/// The frames of the app. They are taken out of the pipe at once, whatever the model is doing.
final class LiveInbox: @unchecked Sendable {
    private let lock = NSCondition()
    private var queue = LiveQueue()
    /// For TinyASR, which is asked about the others only.
    private var quick: QuickQueue?, signals: [QuickSignal] = []
    static let quickStream = 0

    enum Next {
        case frame(LiveFrame, dropped: [(stream: Int, seconds: Double)])
        /// `isLate`: sound of the same side waits, so there is no time for anything that is not needed.
        case signal(QuickSignal, isLate: Bool)
    }

    /// `isQuick`: somebody will ask for `nextQuick`.
    init(isQuick: Bool) { quick = isQuick ? QuickQueue() : nil }

    /// The end of the input is the end of the app or of its interest: nothing is worth finishing then.
    func listen() {
        Thread.detachNewThread {
            do {
                while let frame = try LiveFrame(Self.read) {
                    self.lock.withLock {
                        self.queue.add(frame)
                        if frame.stream == Self.quickStream { self.quick?.add(frame) }
                        self.lock.broadcast()
                    }
                }
            } catch { Surroundings.leave(Surroundings.Exit.failed, "the sound comes damaged") }
            _exit(0)
        }
    }

    /// Waits until there is something. A signal comes after all sound it speaks of.
    func next() -> Next {
        lock.withLock {
            while true {
                if let signal = signals.first, queue.hasReached(signal.heard, stream: Self.quickStream) {
                    signals.removeFirst()
                    return .signal(signal, isLate: queue.waiting(stream: Self.quickStream) > 0.5)
                }
                if let frame = queue.next() { return .frame(frame, dropped: queue.takeDropped()) }
                lock.wait()
            }
        }
    }

    func nextQuick() -> (frames: [LiveFrame], isBroken: Bool) {
        lock.withLock {
            while quick?.isEmpty == true { lock.wait() }
            return quick?.take() ?? ([], false)
        }
    }

    func tell(_ new: [QuickSignal]) {
        if new.isEmpty { return }
        lock.withLock {
            signals += new
            lock.broadcast()
        }
    }

    func quickIsOver() { lock.withLock { quick = nil } }

    private static func read(_ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count), filled = 0
        while filled < count {
            let more = bytes.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress! + filled, count - filled) }
            if more == 0 || more < 0 && errno != EINTR { return nil }
            filled += max(0, more)
        }
        return bytes
    }
}

/// Writes down a conversation while it goes on. One model for both sides, a detector for each.
final class LiveTranscriber {
    /// What was being said when TinyASR heard a question mark, written down before anybody knows whether it stays.
    private struct Draft {
        var start, end: Double
        var phrase: GigaModel.Phrase?
    }

    /// Seconds between two drafts.
    private static let draftPause = 1.0
    private static let quick = LiveInbox.quickStream

    private let model: GigaModel
    private let detectors: [SpeechDetector]
    private let report: (SpeechReport) throws -> Void
    private var tracks = [LiveTrack](repeating: LiveTrack(), count: LiveFrame.streams)
    private var draft: Draft?, lastDraft = -Double.infinity
    /// The mark that may go again, and that nothing is written down for it yet.
    private var possible: QuickSignal?, needsDraft = false
    /// Only a pause after it is missing.
    private var awaited: QuickSignal?
    /// The last mark that has ended a phrase. It is told more than once.
    private var settled: QuickSignal?

    init(_ files: GigaFiles, threads: Int, report: @escaping (SpeechReport) throws -> Void) throws {
        let runtime = try OnnxRuntime()
        self.report = report
        model = try GigaModel(files, threads: threads, runtime)
        detectors = try tracks.map { _ in try SpeechDetector(files.detector, runtime) }
        // The first run takes longer than the others.
        _ = try model.phrase([Float](repeating: 0, count: LiveFrame.sampleRate))
    }

    func run(_ inbox: LiveInbox) throws -> Never {
        try report(.ready)
        while true {
            try autoreleasepool {
                switch inbox.next() {
                case .frame(let frame, let dropped):
                    for (stream, seconds) in dropped { try report(.lag(track: stream, dropped: seconds)) }
                    for event in try events(frame) { try tell(event, frame.stream) }
                    if frame.stream == Self.quick, needsDraft { try writeAhead() }
                    if frame.stream == Self.quick, let awaited { try cut(awaited, before: nil) }
                case .signal(let signal, let isLate): try take(signal, isLate: isLate)
                }
            }
        }
    }

    private func events(_ frame: LiveFrame) throws -> [LiveTrack.Event] {
        let detector = detectors[frame.stream]
        var events: [LiveTrack.Event] = []
        if frame.kind != .audio || tracks[frame.stream].goesBack(to: frame.start) {
            events = frame.kind == .reset ? [.quiet] : try tracks[frame.stream].finish(probability: detector.probability)
            tracks[frame.stream] = LiveTrack()
            if frame.stream == Self.quick { (draft, lastDraft, possible, awaited, settled) = (nil, -.infinity, nil, nil, nil) }
            try detector.reset()
        }
        if frame.kind != .audio { return events }
        return try events + tracks[frame.stream].add(frame.samples, start: frame.start, probability: detector.probability)
    }

    private func tell(_ event: LiveTrack.Event, _ stream: Int) throws {
        switch event {
        case .speech(let start): try report(.speech(track: stream, start: start))
        case .quiet: try report(.quiet(track: stream))
        case .piece(let samples, let start):
            if stream != Self.quick { return try report(phrase(try model.phrase(samples), start, stream)) }
            let end = start + Double(samples.count) / Double(LiveFrame.sampleRate), said = phrase(try written(samples, start, end), start, stream)
            guard let mark = awaited else { return try report(said) }
            if mark.at < end + LiveTrack.late { awaited = nil }
            // One in the middle of it belongs to other words.
            if mark.at > end - LiveTrack.early && mark.at < end + LiveTrack.late { try finish(said, mark) } else { try report(said) }
        }
    }

    // MARK: - With TinyASR

    private func take(_ signal: QuickSignal, isLate: Bool) throws {
        try report(.mark(track: Self.quick, kind: signal.kind, at: signal.at, heard: signal.heard, text: signal.text))
        switch signal.kind {
        case .possible:
            awaited = nil
            possible = tracks[Self.quick].isOpen(at: signal.at) ? signal : nil
            needsDraft = possible != nil && !isLate
            try writeAhead()
        case .dropped:
            (possible, awaited, draft) = (nil, nil, nil)
        case .calm, .confirmed: try settle(signal)
        }
    }

    /// A mark often comes up before the last word is over. Without a pause the draft would only be the beginning of a question.
    private func writeAhead() throws {
        guard needsDraft, let possible, tracks[Self.quick].hasPause(after: possible.at), let open = tracks[Self.quick].open,
              open.end - lastDraft >= Self.draftPause else { return }
        (needsDraft, lastDraft) = (false, open.end)
        draft = Draft(start: open.start, end: open.end, phrase: try model.phrase(open.samples))
        guard let said = draft?.phrase, !said.text.isEmpty else { return }
        try report(.draft(track: Self.quick, start: open.start + said.start, end: open.start + said.end, text: said.text))
        // Both hear a question.
        if said.text.hasSuffix("?") { try settle(possible) }
    }

    private func settle(_ signal: QuickSignal) throws {
        if settled?.isSame(as: signal) == true { return }
        guard tracks[Self.quick].isOpen(at: signal.at) else {
            // Its phrase has been told. The app knows whether it still matters.
            settled = signal
            return try report(.asked(track: Self.quick, at: signal.at))
        }
        // Until the cut succeeds, or the phrase ends by itself.
        awaited = signal
        try cut(signal, before: signal.next)
    }

    /// The phrase ends here, however the speaker goes on.
    private func cut(_ mark: QuickSignal, before next: Double?) throws {
        guard case .piece(let samples, let start) = tracks[Self.quick].cut(after: mark.at, before: next) else { return }
        (possible, awaited) = (nil, nil)
        let end = start + Double(samples.count) / Double(LiveFrame.sampleRate)
        try finish(phrase(try written(samples, start, end), start, Self.quick), mark)
    }

    /// Tells a phrase that was a question.
    private func finish(_ said: SpeechReport, _ mark: QuickSignal) throws {
        guard case .phrase(let track, let start, let end, let text, _) = said else { return try report(said) }
        settled = mark
        try report(.phrase(track: track, start: start, end: end, text: text, asked: end))
    }

    /// The draft, if nothing was said between its end and that of this piece.
    private func written(_ samples: [Float], _ start: Double, _ end: Double) throws -> GigaModel.Phrase? {
        defer { draft = nil }
        // The air of a piece may already hold the first sound of the next one.
        let air = Double(SpeechSegmenter.padding) / Double(LiveFrame.sampleRate)
        if let draft, abs(draft.start - start) < 0.05, !tracks[Self.quick].hasSpeech(from: min(draft.end, end - air), to: max(draft.end, end - air)) {
            return draft.phrase
        }
        return try model.phrase(samples)
    }

    private func phrase(_ phrase: GigaModel.Phrase?, _ start: Double, _ stream: Int) -> SpeechReport {
        guard let phrase else { return .quiet(track: stream) }
        return .phrase(track: stream, start: start + phrase.start, end: start + phrase.end, text: phrase.text, asked: phrase.asked.map { start + $0 })
    }
}
