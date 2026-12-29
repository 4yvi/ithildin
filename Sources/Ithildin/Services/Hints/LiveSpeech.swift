import Foundation
import HintCore
import SpeechCore

/// `ithildin-speech --live`: hears what comes into `feed` and tells what was said. A helper that breaks is started once
/// more; if that one breaks soon too, it is over until the next `start`.
@MainActor
final class LiveSpeech {
    enum Event: Equatable, Sendable {
        /// The models are loaded. What has come into the feed before is not lost.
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
    struct Launch: Sendable {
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

    private let launch: @MainActor () async throws -> Launch
    private let pause: Double
    private var child: ChildProcess?
    /// What comes from an earlier helper is not for us any more.
    private var number = 0
    private var work: Task<Void, Never>?
    private var brokenAt: Double?
    private var speaking: Set<Voice> = []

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

    private func forget() -> ChildProcess? {
        defer { child = nil }
        (isOn, isReady, speaking) = (false, false, [])
        number += 1
        work?.cancel()
        work = nil
        feed.close()
        return child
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
        self.child = child
        feed.open { child.write($0) }
    }

    private func heard(_ report: SpeechReport, _ number: Int) {
        guard number == self.number else { return }
        switch report {
        case .ready:
            isReady = true
            onEvent(.ready)
        case .speech(let track, let start):
            guard let voice = Voice(rawValue: track) else { return }
            speaking.insert(voice)
            onEvent(.speech(voice, start: start))
        case .phrase(let track, let start, let end, let text):
            guard let voice = Voice(rawValue: track) else { return }
            speaking.remove(voice)
            onEvent(.phrase(HeardPhrase(voice: voice, start: start, end: end, text: text)))
        case .quiet(let track):
            guard let voice = Voice(rawValue: track) else { return }
            speaking.remove(voice)
            onEvent(.quiet(voice))
        case .lag(let track, let dropped):
            NSLog("Ithildin is too slow to listen: %.0f seconds of side %d are lost", dropped, track)
        case .progress, .done: break
        }
    }

    private func ended(_ end: ChildProcess.End, _ number: Int) {
        guard number == self.number else { return }
        (child, isReady) = (nil, false)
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
        let open = speaking
        speaking = []
        for voice in open { onEvent(.quiet(voice)) }
    }
}
