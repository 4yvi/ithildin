import Foundation
import SpeechCore

/// Transcribes tracks with GigaAM for the app and leaves. A process of its own gives all its memory back at the end, and
/// what breaks in it does not break a recording.
guard let arguments = SpeechArguments(CommandLine.arguments.dropFirst()) else {
    let parts = SpeechArguments.Part.allCases.map { "--\($0.rawValue) FILE" }.joined(separator: " ")
    Surroundings.leave(Surroundings.Exit.usage, "usage: ithildin-speech \(parts) TRACK...\nIt ends when its standard input does.")
}
// First of all: ONNX Runtime is only loaded after this.
Surroundings.shutTheNetwork()
let channel = Surroundings.takeOutput()
Surroundings.leaveWithTheApp()

func file(_ part: SpeechArguments.Part) -> URL { URL(fileURLWithPath: arguments.files[part] ?? "") }

do {
    let files = GigaFiles(
        encoder: file(.encoder), decoder: file(.decoder), joint: file(.joint), vocabulary: file(.vocabulary),
        features: file(.features), detector: file(.detector)
    )
    // More than six bring nothing, and the rest of the Mac needs some too.
    let threads = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
    let transcriber = try GigaTranscriber(files, threads: threads)
    try transcriber.transcribe(arguments.tracks.map { URL(fileURLWithPath: $0) }) { try channel.write(contentsOf: $0.line) }
    try channel.write(contentsOf: SpeechReport.done.line)
} catch {
    Surroundings.leave(Surroundings.Exit.failed, "\(error)")
}
