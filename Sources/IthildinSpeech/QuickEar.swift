#if canImport(CTinyASR)
import CTinyASR
import Foundation
import SpeechCore

/// TinyASR listens beside GigaAM, in a thread of its own. It hears a question about a second before GigaAM would have been
/// asked, but too many words wrong, so it only tells where one ends.
final class QuickEar: @unchecked Sendable {
    enum Problem: Error { case refused(String) }

    private static let language = "ru", threads: UInt32 = 2, stack = 8 << 20
    private let models: OpaquePointer
    private var session: OpaquePointer?
    private var track = QuickTrack()

    init(model: String, detector: String) throws {
        var complaint = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(model, detector, &complaint, complaint.count) else { throw Problem.refused(Self.text(complaint)) }
        self.models = models
        tinyasr_set_threads(models, Self.threads)
        try begin()
    }

    /// Whatever happens to it, GigaAM goes on.
    static func listen(_ inbox: LiveInbox, model: String, detector: String) {
        let thread = Thread {
            do {
                let ear = try QuickEar(model: model, detector: detector)
                while true { try autoreleasepool { inbox.tell(try ear.hear(inbox.nextQuick())) } }
            } catch {
                FileHandle.standardError.write(Data("ithildin-speech: TinyASR: \(error)\n".utf8))
                inbox.quickIsOver()
            }
        }
        thread.stackSize = stack
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func hear(_ sound: (frames: [LiveFrame], isBroken: Bool)) throws -> [QuickSignal] {
        var signals = sound.isBroken ? try anew() : []
        for frame in sound.frames where !frame.samples.isEmpty {
            if !track.add(start: frame.start, count: frame.samples.count) {
                signals += try anew()
                _ = track.add(start: frame.start, count: frame.samples.count)
            }
            // The text belongs to the session until its next call.
            guard let said = tinyasr_session_push(session, frame.samples, frame.samples.count) else { throw Problem.refused("no answer") }
            signals += try track.hear(Data(bytes: said, count: strlen(said)))
        }
        return signals
    }

    private func anew() throws -> [QuickSignal] {
        defer { track = QuickTrack() }
        try begin()
        return track.end()
    }

    private func begin() throws {
        tinyasr_session_free(session)
        var complaint = [CChar](repeating: 0, count: 512)
        session = tinyasr_session_new(models, Self.language, nil, 0, 0, &complaint, complaint.count)
        if session == nil { throw Problem.refused(Self.text(complaint)) }
    }

    private static func text(_ letters: [CChar]) -> String { String(decoding: letters.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
}
#endif
