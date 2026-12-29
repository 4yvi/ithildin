import AVFoundation
import Foundation
import IthildinKit
import RecorderCore
import Testing
@testable import Ithildin

private let speech = ProcessInfo.processInfo.environment["ITHILDIN_SPEECH"]

/// With the real models, by hand only: they need gigabytes. Make two short files and name their folder:
///
///     say -o /tmp/speech/me.aiff "…"; say -o /tmp/speech/others.aiff "…"
///     ITHILDIN_SPEECH=/tmp/speech swift test --filter SpeechTests
///
/// With `ITHILDIN_SPEECH_MODEL=apple` macOS writes the transcript, in the language of `ITHILDIN_SPEECH_LANGUAGE`, with
/// `giga` GigaAM does, from the folder `models` in there; what is missing is downloaded with `ITHILDIN_SPEECH_DOWNLOAD=1`.
/// Then there is no summary. The texts stay in that folder.
@MainActor
struct SpeechTests {
    @Test(.enabled(if: speech != nil), .timeLimit(.minutes(3))) func aRecordingIsWrittenDown() async throws {
        let base = URL(fileURLWithPath: try #require(speech), isDirectory: true)
        let home = HomeFolder(environment: ["ITHILDIN_HOME": base.path], applicationSupport: base)
        let recorder = Transcriber(engines: engines(home))
        let environment = ProcessInfo.processInfo.environment
        let model = environment["ITHILDIN_SPEECH_MODEL"].flatMap(SpeechModel.init) ?? .whisper, isWhisper = model == .whisper
        recorder.choice = { SpeechChoice(model: model, language: environment["ITHILDIN_SPEECH_LANGUAGE"] ?? "") }
        recorder.writesSummary = { isWhisper }
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let folder = try SessionStore.create(in: base.appendingPathComponent("Recordings"), RecordingManifest(
            startedAt: start, endedAt: start + 20, trigger: .manual, tracks: RetentionPolicy.audioFiles, eventTitle: "Moon base"
        ))
        for name in ["me", "others"] {
            let file = try AVAudioFile(forReading: base.appendingPathComponent(name + ".aiff"))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let seconds = Double(file.length) / file.processingFormat.sampleRate, offset = name == "me" ? 0.0 : 8.0
            let writer = try TrackWriter(url: folder.appendingPathComponent(name + ".m4a"), channels: name == "me" ? 1 : 2, bitRate: 64_000)
            writer.append(buffer, end: offset + seconds)
            writer.finish()
        }
        var states: [String] = []
        recorder.onChange = {
            let status = recorder.live[folder.lastPathComponent]
            states.append("\(status?.state.rawValue ?? "none") \(status?.progress ?? 0)")
        }
        recorder.enqueue(folder)
        while recorder.isWorking { try await Task.sleep(for: .milliseconds(50)) }
        print(states)
        #expect(recorder.live[folder.lastPathComponent]?.state == .done, "\(recorder.live)")
        #expect(SessionStore.hasText(SessionStore.transcriptFile, in: folder) && SessionStore.hasText(SessionStore.summaryFile, in: folder) == isWhisper)
    }

    private func engines(_ home: HomeFolder) -> LocalEngines {
        let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MeetingReporter/models")
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return LocalEngines(
            models: ModelLocator(own: home.url.appendingPathComponent("models"), others: [models]),
            server: package.appendingPathComponent("Vendor/bin/llama-server"),
            helper: LocalEngines.bundledHelper(package.appendingPathComponent(".build/debug/Ithildin")),
            mayDownload: ProcessInfo.processInfo.environment["ITHILDIN_SPEECH_DOWNLOAD"] == "1"
        )
    }
}
