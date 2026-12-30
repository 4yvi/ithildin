import AVFoundation
import CalendarCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import RecorderCore

/// Plays a recording to the hints at its own pace, as if the meeting went on now. Everything is as in life but the source
/// of the sound. What happens goes line by line into a log, and in the end it is added up.
struct HintsReplayOptions: Equatable {
    static let name = "--hints-replay"
    static let usage = """
    ITHILDIN_HOME=<folder> Ithildin \(name) <others> [--me <file>]
      --from <mm:ss>, --to <mm:ss>  a part of it
      --hint-mode int|work
      --folders <a,b>       where to look for answers, the main one first. Not inside of ITHILDIN_HOME
      --no-main-folder      none of them is the main one, as for somebody who has not chosen any
      --models <folder>     where the speech model lies, if not in ITHILDIN_HOME/models
      --no-claude           only listens
      --no-topics           at work: answers questions only
      --log <file>          one JSON per line, otherwise it is printed
    """

    var others: String
    var me: String?
    var from = 0.0
    var to: Double?
    var mode = HintMode.interview
    var folders: [String] = [], hasMainFolder = true
    var models: String?
    var usesClaude = true
    var followsTopics = true
    var log: String?

    init(_ arguments: [String]) throws {
        var reader = ArgumentReader(rest: arguments[...]), others: String?
        while let name = reader.next() {
            switch name {
            case Self.name: others = try reader.value(name)
            case "--me": me = try reader.value(name)
            case "--from": from = try Self.seconds(name, reader.value(name))
            case "--to": to = try Self.seconds(name, reader.value(name))
            case "--hint-mode": mode = try reader.choice(name)
            case "--folders": folders = try reader.value(name).split(separator: ",").map { URL(fileURLWithPath: String($0)).path }
            case "--no-main-folder": hasMainFolder = false
            case "--models": models = try reader.value(name)
            case "--no-claude": usesClaude = false
            case "--no-topics": followsTopics = false
            case "--log": log = try reader.value(name)
            default: throw LaunchOptions.Problem(message: "\(name) is not for \(Self.name)")
            }
        }
        guard let others else { throw LaunchOptions.Problem(message: "\(Self.name) needs a file") }
        self.others = others
        if let to, to <= from { throw LaunchOptions.Problem(message: "--to has to be after --from") }
    }

    private static func seconds(_ name: String, _ text: String) throws -> Double {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2, let minutes = parts[0], let seconds = parts[1], minutes >= 0, (0..<60).contains(seconds) else {
            throw LaunchOptions.Problem(message: "\(name) needs <mm:ss>")
        }
        return Double(minutes * 60 + seconds)
    }
}

@MainActor
enum HintsReplayCommand {
    /// A recording that only says it is one.
    private final class Recorder: HintRecording {
        var running: OngoingCall?, call: OngoingCall?, recordingFolder: URL?, recordingSince: Date?
        let tap = SoundTap(), usualFolder: String, isListening = true
        var watchesForHints = false
        private let engines: LocalEngines

        var isOnCall: Bool { running != nil }
        let othersUseMicrophone: Bool? = nil
        var hintsWantMicrophone = false
        let callUsesMicrophone = false

        init(home: HomeFolder, models: String?) {
            usualFolder = home.url.appendingPathComponent("Recordings").path
            engines = LocalEngines(
                models: ModelLocator(own: home.url.appendingPathComponent("models"), others: models.map { [URL(fileURLWithPath: $0, isDirectory: true)] } ?? []),
                server: nil, helper: LocalEngines.bundledHelper(Bundle.main.executableURL), mayDownload: false
            )
        }

        func begin() throws {
            let folder = URL(fileURLWithPath: usualFolder).appendingPathComponent("replay-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            (running, recordingFolder, recordingSince) = (OngoingCall(since: Date(), eventID: nil), folder, Date())
        }

        func soundClosed() async {}
        func liveSpeech(progress: (Int) -> Void) async throws -> LiveSpeech.Launch { try await engines.liveSpeech(isBeside: false) }
    }

    /// One file, in pieces as short as those of a real recording.
    private struct Track {
        let voice: Voice, file: AVAudioFile, end: AVAudioFramePosition
        static let milliseconds = 20

        init(_ voice: Voice, _ path: String, from: Double, to: Double?) throws {
            (self.voice, file) = (voice, try AVAudioFile(forReading: URL(fileURLWithPath: path)))
            let rate = file.processingFormat.sampleRate
            end = min(file.length, to.map { AVAudioFramePosition($0 * rate) } ?? file.length)
            file.framePosition = min(AVAudioFramePosition(from * rate), end)
        }

        func next() throws -> AVAudioPCMBuffer? {
            let format = file.processingFormat, count = min(AVAudioFrameCount(format.sampleRate * Double(Self.milliseconds) / 1000), AVAudioFrameCount(max(end - file.framePosition, 0)))
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
            try file.read(into: buffer, frameCount: count)
            return buffer.frameLength > 0 ? buffer : nil
        }
    }

    private final class Log {
        private let began = ContinuousClock.now, file: FileHandle
        /// Where the clock of the sound stood when the file began.
        var start: Double?
        private let from: Double
        private(set) var counts: [String: Int] = [:], delays: [Int] = [], phraseDelays: [Int] = [], deep: Set<Int> = []
        private(set) var tokens: [String: (messages: Int, input: Int, cached: Int, output: Int)] = [:]
        private(set) var lastAt = ContinuousClock.now

        init(_ path: String?, from: Double) throws {
            self.from = from
            guard let path else {
                file = .standardOutput
                return
            }
            try Data().write(to: URL(fileURLWithPath: path))
            file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        }

        func write(_ event: String, _ fields: [String: Any], at now: Double) {
            if event != "usage" { lastAt = .now }
            var line = fields
            let passed = ContinuousClock.now - began, ms = fields["ms"] as? Int ?? 0
            (line["event"], line["t"]) = (event, Int(passed / .milliseconds(1)))
            if let start {
                func place(_ time: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.2f", time - start + from)) }
                line["audio"] = place(now)
                for key in ["start", "end", "asked", "sent", "heard"] { if let time = fields[key] as? Double { line[key] = place(time) } }
            }
            switch event {
            case "shown": delays.append(ms)
            case "phrase": phraseDelays.append(ms)
            case "deep": if let card = fields["card"] as? Int { deep.insert(card) }
            case "usage":
                var sum = tokens[fields["role"] as? String ?? ""] ?? (0, 0, 0, 0)
                sum.messages += 1
                sum.input += fields["input"] as? Int ?? 0
                sum.cached += fields["cached"] as? Int ?? 0
                sum.output += fields["output"] as? Int ?? 0
                tokens[fields["role"] as? String ?? ""] = sum
            default: break
            }
            counts[event, default: 0] += 1
            if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) { file.write(data + Data("\n".utf8)) }
        }

        func summary(lost: Double) -> String {
            func count(_ event: String) -> Int { counts[event] ?? 0 }
            func spread(_ values: [Int]) -> String {
                let sorted = values.sorted()
                if sorted.isEmpty { return "none" }
                func share(_ part: Double) -> Int { sorted[min(Int((Double(sorted.count) * part).rounded(.up)), sorted.count) - 1] }
                return "median \(share(0.5)) ms, 90% within \(share(0.9)) ms, of \(sorted.count)"
            }
            var lines = [
                "phrases \(count("phrase")), utterances \(count("utterance")), candidates \(count("candidate")), asked the gate \(count("gate")), directly \(count("direct")), "
                    + "cards \(count("question")), deep searches \(deep.count), dropped \(count("dropped")), errors \(count("error"))",
                "topics: asked \(count("topic_asked")), cards \(count("topic")), dropped \(count("topic_dropped"))",
                "explanations: answered anew \(count("clarified")), kept \(count("kept"))",
                "from the end of a phrase to its text: \(spread(phraseDelays))",
                "from the end of a question to the first words on the screen: \(spread(delays))",
                "sound that was given up: \(lost) s"
            ]
            for (role, sum) in tokens.sorted(by: { $0.key < $1.key }) {
                lines.append("tokens, \(role): \(sum.messages) messages, read \(sum.input), \(sum.cached) of them from the cache, written \(sum.output)")
            }
            return lines.joined(separator: "\n")
        }
    }

    static func run(_ options: HintsReplayOptions, home: HomeFolder) async throws {
        let tracks = try [Track(.them, options.others, from: options.from, to: options.to)]
            + (options.me.map { [try Track(.me, $0, from: options.from, to: options.to)] } ?? [])
        let recorder = Recorder(home: home, models: options.models), log = try Log(options.log, from: options.from)
        var settings = Settings(), world = HintWorld.live(home: home)
        (settings.hints.mode, settings.hints.mainFolder) = (options.mode, options.hasMainFolder ? options.folders.first ?? "" : "")
        (settings.hints.folders, settings.hints.knowsProjects) = (Array(options.folders.dropFirst(options.hasMainFolder ? 1 : 0)), false)
        if !options.usesClaude { world.claude = { nil } }
        world.followsTopics = options.followsTopics
        let service = HintService(world: world, recorder: recorder, settings: settings)
        service.journal = { [unowned service] in log.write($0, $1, at: service.clock) }
        try recorder.begin()
        service.recorderChanged()
        service.setOn(true)
        // In life it is switched on before anybody asks.
        let patience = ContinuousClock.now + .seconds(25)
        while options.usesClaude, service.hints.phase == .starting, service.hints.trouble == nil, .now < patience { try await Task.sleep(for: .milliseconds(100)) }
        if options.usesClaude { log.write("ready", ["trouble": service.hints.trouble.map { "\($0)" } ?? ""], at: service.clock) }

        log.start = service.clock
        let began = ContinuousClock.now
        for step in 1... {
            let pieces = try tracks.compactMap { track in try track.next().map { (track.voice, $0) } }
            if pieces.isEmpty { break }
            // A piece is there when its last sample has been heard.
            try await Task.sleep(until: began + .milliseconds(Track.milliseconds * step), tolerance: .milliseconds(2))
            for (voice, buffer) in pieces { recorder.tap.offer(voice, buffer) }
        }
        // The last question may come with the last word.
        let end = ContinuousClock.now + .seconds(60)
        while .now < end, service.hints.isBusy || .now - max(log.lastAt, end - .seconds(60)) < .seconds(5) { try await Task.sleep(for: .milliseconds(200)) }
        let lost = service.lostSound
        service.setOn(false)
        service.stop()
        let gone = ContinuousClock.now + .seconds(5)
        while !ClaudeProcess.running.isEmpty, .now < gone { try await Task.sleep(for: .milliseconds(50)) }
        print(log.summary(lost: lost))
        if let file = recorder.recordingFolder?.appendingPathComponent(HintsFile.name), FileManager.default.fileExists(atPath: file.path) {
            print("the hints of it: \(file.path)")
        }
    }
}
