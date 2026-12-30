import Foundation
import SpeechCore

/// Transcribes tracks with GigaAM for the app and leaves, or listens to a conversation until its input ends. A process of its own gives all its memory back at the end, and
/// what breaks in it does not break a recording.
guard let arguments = SpeechArguments(CommandLine.arguments.dropFirst()) else {
    let parts = SpeechArguments.Part.allCases.map { "--\($0.rawValue) FILE" }.joined(separator: " ")
    Surroundings.leave(Surroundings.Exit.usage, "usage: ithildin-speech \(parts) [--threads N] TRACK...|[--quick FILE] --live\nIt ends when its standard input does.")
}
// First of all: ONNX Runtime is only loaded after this.
Surroundings.shutTheNetwork()
let channel = Surroundings.takeOutput()
let inbox = LiveInbox(isQuick: arguments.quick != nil)
if arguments.isLive { inbox.listen() } else { Surroundings.leaveWithTheApp() }

func file(_ part: SpeechArguments.Part) -> URL { URL(fileURLWithPath: arguments.files[part] ?? "") }

do {
    let files = GigaFiles(
        encoder: file(.encoder), decoder: file(.decoder), joint: file(.joint), vocabulary: file(.vocabulary),
        features: file(.features), detector: file(.detector)
    )
    // More than six bring nothing, and the rest of the Mac needs some too.
    let threads = arguments.threads ?? min(6, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
    if arguments.isLive {
        #if canImport(CTinyASR)
        if let quick = arguments.quick { QuickEar.listen(inbox, model: quick, detector: files.detector.path) }
        #endif
        try LiveTranscriber(files, threads: threads) { try channel.write(contentsOf: $0.line) }.run(inbox)
    }
    let transcriber = try GigaTranscriber(files, threads: threads)
    try transcriber.transcribe(arguments.tracks.map { URL(fileURLWithPath: $0) }) { try channel.write(contentsOf: $0.line) }
    try channel.write(contentsOf: SpeechReport.done.line)
} catch {
    Surroundings.leave(Surroundings.Exit.failed, "\(error)")
}
