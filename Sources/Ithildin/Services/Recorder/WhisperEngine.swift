import Dispatch
import Foundation
import RecorderCore
import Synchronization
#if canImport(CWhisper)
import CWhisper
#endif

/// Whisper as one of the models to choose from. It hears the language by itself.
struct WhisperSpeech: SpeechEngine {
    var files: ModelFiles

    var isAvailable: Bool { WhisperEngine.isAvailable }

    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech {
        guard isAvailable else { throw WhisperEngine.Problem.unavailable }
        let model = try await files.url(ModelCatalog.whisper, progress)
        // Better without it than not at all.
        let voiceModel = try? await files.url(ModelCatalog.vad, { _, _ in })
        try Task.checkCancellation()
        progress(.transcribing, 0)
        let stop = WhisperEngine.Stop()
        return try await withTaskCancellationHandler {
            // Not a task: it would hold one of the few threads all tasks share.
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result {
                        try WhisperEngine.transcribe(tracks, model: model, voiceModel: voiceModel, stop: stop) { progress(.transcribing, $0) }
                    })
                }
            }
        } onCancel: {
            stop.set()
        }
    }

    func settle(until deadline: DispatchTime) { _ = WhisperEngine.work.wait(timeout: deadline) }
}

/// Whisper.cpp behind its C functions. Heavy: a thread of its own, please.
enum WhisperEngine {
    enum Problem: LocalizedError {
        case unavailable, notLoaded, failed(Int32)

        var errorDescription: String? {
            switch self {
            case .unavailable: "This build cannot transcribe"
            case .notLoaded: "The speech model does not open"
            case .failed(let code): "The transcript has failed (\(code))"
            }
        }
    }

    /// Tells the work to end. Whisper asks for it many times a second.
    final class Stop: Sendable {
        private let isSet = Atomic(false)
        func set() { isSet.store(true, ordering: .relaxed) }
        var value: Bool { isSet.load(ordering: .relaxed) }
    }

    /// Whatever is loaded right now. The app must not quit before it is empty: Metal would take that for a crash.
    static let work = DispatchGroup()

    static var isAvailable: Bool {
        #if canImport(CWhisper)
        true
        #else
        false
        #endif
    }

    #if canImport(CWhisper)
    private final class Watch {
        let progress: @Sendable (Int) -> Void, stop: Stop
        init(_ progress: @escaping @Sendable (Int) -> Void, _ stop: Stop) { (self.progress, self.stop) = (progress, stop) }
    }

    /// `tracks` are read one after another, `progress` goes from 0 to 100 over all of them.
    static func transcribe(
        _ tracks: [SpeechTrack], model: URL, voiceModel: URL?, stop: Stop, progress: @escaping @Sendable (Int) -> Void
    ) throws -> Speech {
        work.enter()
        defer { work.leave() }
        var options = whisper_context_default_params()
        options.use_gpu = true
        guard let context = whisper_init_from_file_with_params(model.path, options) else { throw Problem.notLoaded }
        defer { whisper_free(context) }
        var speech = Speech(model: ModelCatalog.whisper.id, hasInventions: true)
        for (index, track) in tracks.enumerated() {
            if stop.value { throw CancellationError() }
            let samples = try AudioLoader.samples(track.url), count = tracks.count
            let found = try read(samples, context, voiceModel, Watch({ progress((index * 100 + $0) / count) }, stop))
            speech.language = speech.language ?? found.language
            speech.segments += found.segments.map { segment in
                var segment = segment
                segment.speaker = track.speaker
                return segment
            }
        }
        return speech
    }

    private static func read(_ samples: [Float], _ context: OpaquePointer, _ voiceModel: URL?, _ watch: Watch) throws -> Speech {
        var options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        options.n_threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
        options.print_progress = false
        options.print_realtime = false
        options.print_timestamps = false
        options.print_special = false
        options.translate = false
        // Without the text before: otherwise a phrase repeated in one window is suggested to the next, without an end.
        options.n_max_text_ctx = 0
        // Whisper gets only what sounds like speech, or it makes up phrases in the silence. The strings have to live until
        // the end.
        let voicePath = voiceModel.flatMap { strdup($0.path) }, language = strdup("auto")
        defer {
            free(voicePath)
            free(language)
        }
        options.vad = voicePath != nil
        options.vad_model_path = voicePath.map { UnsafePointer($0) }
        options.language = language.map { UnsafePointer($0) }
        let pointer = Unmanaged.passRetained(watch)
        defer { pointer.release() }
        options.progress_callback = { _, _, percent, data in
            if let data { Unmanaged<Watch>.fromOpaque(data).takeUnretainedValue().progress(Int(percent)) }
        }
        options.progress_callback_user_data = pointer.toOpaque()
        options.abort_callback = { data in data.map { Unmanaged<Watch>.fromOpaque($0).takeUnretainedValue().stop.value } ?? false }
        options.abort_callback_user_data = pointer.toOpaque()

        let code = samples.withUnsafeBufferPointer { whisper_full(context, options, $0.baseAddress, Int32($0.count)) }
        if watch.stop.value { throw CancellationError() }
        guard code == 0 else { throw Problem.failed(code) }

        // In the time of the track, like the segments. Without the voice model there are none.
        let intervals = SpeechIntervals((0..<whisper_full_n_vad_segments(context)).map { index in
            (Double(whisper_full_get_vad_segment_t0(context, index)) / 100, Double(whisper_full_get_vad_segment_t1(context, index)) / 100)
        })
        var speech = Speech(model: ModelCatalog.whisper.id, hasInventions: true)
        for index in 0..<whisper_full_n_segments(context) {
            guard let text = whisper_full_get_segment_text(context, index) else { continue }
            var segment = TranscriptSegment(
                start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100, text: String(cString: text), speaker: .me
            )
            segment.start = intervals.start(of: segment)
            speech.segments.append(segment)
        }
        // Without speech there is no language either, Whisper would say English.
        if !speech.segments.isEmpty, let name = whisper_lang_str(whisper_full_lang_id(context)) { speech.language = String(cString: name) }
        return speech
    }
    #else
    static func transcribe(
        _ tracks: [SpeechTrack], model: URL, voiceModel: URL?, stop: Stop, progress: @escaping @Sendable (Int) -> Void
    ) throws -> Speech {
        throw Problem.unavailable
    }
    #endif
}
