import Foundation
import HintCore
import SpeechCore

/// `ithildin-speech --live`: hears what comes into `feed` and tells what was said. A helper that breaks is started once
/// more; if that one breaks soon too, it is over until the next `start`.
@MainActor
final class LiveSpeech {
    enum Event: Equatable, Sendable {
        /// The models are loaded. What has come into the feed before is not lost. Comes again after every new start.
        case ready
        /// Somebody has begun to speak. A phrase or `quiet` follows.
        case speech(Voice, start: Double)
        case phrase(HeardPhrase)
        /// Nobody speaks, and it was no phrase. Also the last answer to a flush, and what is told when the helper breaks.
        case quiet(Voice)
        /// Nothing more comes. Why, for the owner to read.
        case failed(String)
    }

    /// The program with the files of its model.
    struct Launch: Equatable, Sendable {
        var program: URL
        var arguments: SpeechArguments
        var quality = DispatchQoS.QoSClass.userInitiated

        /// A recording that is written down at the same time gets most of the Mac.
        init(program: URL, files: [SpeechArguments.Part: String], isBeside: Bool) {
            self.program = program
            arguments = SpeechArguments(live: files, threads: isBeside ? 2 : min(3, max(2, ProcessInfo.processInfo.activeProcessorCount - 2)))
            quality = isBeside ? .utility : .userInitiated
        }
    }

    var onEvent: (Event) -> Void = { _ in }
    /// The sound goes in here, from any thread.
    nonisolated let feed = LiveFeed()

    private(set) var isReady = false
    /// It listens, or will in a moment.
    private(set) var isOn = false
    /// Of the helper that runs.
    var processIdentifier: pid_t? { child?.identifier }

    /// How long until the next try, and how soon a second failure is one too many.
    private static let pause = 2.0, calm = 60.0
    /// So long nobody has to speak before a helper is exchanged.
    private static let rest = 1.0

    private let launch: @MainActor () async throws -> Launch
    private let pause: Double
    private var child: ChildProcess?
    /// What comes from an earlier helper is not for us any more.
    private var number = 0
    private var work: Task<Void, Never>?
    private var brokenAt: Double?
    private var speaking: Set<Voice> = []
    /// They have been told to finish or to forget, and the answer is not here yet.
    private var awaited: Set<Voice> = []
    private var current: Launch?
    private var wantsFresh = false
    private var exchange: Task<Void, Never>?

    /// `launch` is asked before every start. It may take its time and bring the files first.
    init(pause: Double = LiveSpeech.pause, launch: @escaping @MainActor () async throws -> Launch) { (self.pause, self.launch) = (pause, launch) }

    deinit { child?.stop() }

    func start() {
        if isOn { return }
        (isOn, brokenAt) = (true, nil)
        run(after: 0)
    }

    /// The helper ends by itself a moment later. Nothing is told any more.
    func stop() { forget()?.stop() }

    /// For the end of the app: does not wait.
    func stopNow() { forget()?.stopNow() }

    /// The owner has finished his question: what he has said until now is a phrase. After everything else `quiet` comes, also
    /// when nobody listens or the helper breaks. The microphone has to be closed first: `await AskMicrophone.stop()`, then
    /// this. Sound that comes later belongs to the next phrase.
    func flush(_ voice: Voice) { tell(.flush, voice) }

    /// What has been said until now is forgotten: the sound comes from somewhere else. `quiet` answers, like above.
    func reset(_ voice: Voice) { tell(.reset, voice) }

    private func tell(_ kind: LiveFrame.Kind, _ voice: Voice) {
        guard child != nil else {
            speaking.remove(voice)
            return onEvent(.quiet(voice))
        }
        awaited.insert(voice)
        let number = number
        feed.tell(kind, voice) { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, number == self.number, self.awaited.contains(voice) else { return }
                    self.fellSilent(voice)
                    self.onEvent(.quiet(voice))
                }
            }
        }
    }

    /// `launch` may have another answer now. When it has, a new helper takes over as soon as nobody has spoken for a moment.
    /// Nothing has to be connected anew, and new sound waits for the new one. While somebody speaks all the time the old one stays.
    func refresh() {
        if !isOn { return }
        wantsFresh = true
        exchangeSoon()
    }

    private func exchangeSoon() {
        exchange?.cancel()
        exchange = nil
        guard wantsFresh, isReady, speaking.isEmpty, awaited.isEmpty else { return }
        exchange = Task { [weak self, launch] in
            try? await Task.sleep(for: .seconds(Self.rest))
            if Task.isCancelled { return }
            // The old one goes on listening meanwhile. Without an answer it simply stays.
            let new = try? await launch()
            // Cancelled when somebody has begun to speak: then the next silence is waited for.
            guard let self, !Task.isCancelled else { return }
            self.wantsFresh = false
            guard let new, new != self.current else { return }
            let old = self.child
            do { try self.begin(new, self.number + 1) } catch { return NSLog("Ithildin keeps its live speech helper: %@", error.localizedDescription) }
            self.number += 1
            self.isReady = false
            old?.stop()
        }
    }

    private func fellSilent(_ voice: Voice) {
        speaking.remove(voice)
        awaited.remove(voice)
        exchangeSoon()
    }

    private func forget() -> ChildProcess? {
        defer { child = nil }
        (isOn, isReady, speaking, awaited) = (false, false, [], [])
        dropExchange()
        number += 1
        work?.cancel()
        work = nil
        feed.close()
        return child
    }

    private func dropExchange() {
        wantsFresh = false
        exchange?.cancel()
        exchange = nil
    }

    private func run(after seconds: Double) {
        number += 1
        let number = number
        work = Task { [weak self, launch] in
            do {
                if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
                let launch = try await launch()
                guard let self, self.number == number else { return }
                try self.begin(launch, number)
            } catch {
                guard let self, self.number == number else { return }
                // Files that are missing do not come by trying again.
                self.fail(error.localizedDescription)
            }
        }
    }

    private func begin(_ launch: Launch, _ number: Int) throws {
        let child = try ChildProcess(.init(
            program: launch.program, arguments: launch.arguments.words,
            // Pieces of speech have many lengths. Without this the system keeps the memory of each for the next one.
            environment: ["MallocLargeCache": "0", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()],
            quality: launch.quality,
            // Ten seconds of both sides.
            mostWaiting: 10 * LiveFrame.streams * LiveFrame.sampleRate * MemoryLayout<Float>.size
        )) { [weak self] line in
            guard let report = try? JSONDecoder().decode(SpeechReport.self, from: line) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(report, number) } }
        } onEnd: { [weak self] end in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(end, number) } }
        }
        (self.child, current) = (child, launch)
        feed.open { child.write($0, isUrgent: $1) }
    }

    private func heard(_ report: SpeechReport, _ number: Int) {
        guard number == self.number else { return }
        switch report {
        case .ready:
            isReady = true
            exchangeSoon()
            onEvent(.ready)
        case .speech(let track, let start):
            guard let voice = Voice(rawValue: track) else { return }
            speaking.insert(voice)
            exchangeSoon()
            onEvent(.speech(voice, start: start))
        case .phrase(let track, let start, let end, let text):
            guard let voice = Voice(rawValue: track) else { return }
            speaking.remove(voice)
            exchangeSoon()
            onEvent(.phrase(HeardPhrase(voice: voice, start: start, end: end, text: text)))
        case .quiet(let track):
            guard let voice = Voice(rawValue: track) else { return }
            fellSilent(voice)
            onEvent(.quiet(voice))
        case .lag(let track, let dropped):
            NSLog("Ithildin is too slow to listen: %.0f seconds of side %d are lost", dropped, track)
        case .progress, .done: break
        }
    }

    private func ended(_ end: ChildProcess.End, _ number: Int) {
        guard number == self.number else { return }
        (child, isReady) = (nil, false)
        // The next one is a fresh one anyway.
        dropExchange()
        feed.close()
        NSLog("Ithildin has lost its live speech helper: %@", end.lastLine)
        let now = feed.now, isAgain = brokenAt.map { now - $0 < Self.calm } ?? false
        brokenAt = now
        if isAgain { return fail(end.lastLine) }
        hush()
        // Whoever has heard that may have stopped it.
        if number == self.number { run(after: pause) }
    }

    private func fail(_ why: String) {
        let number = number
        hush()
        if number != self.number { return }
        _ = forget()
        onEvent(.failed(why))
    }

    /// Nobody waits for a phrase that has gone with its helper.
    private func hush() {
        let open = speaking.union(awaited)
        (speaking, awaited) = ([], [])
        for voice in open { onEvent(.quiet(voice)) }
    }
}
