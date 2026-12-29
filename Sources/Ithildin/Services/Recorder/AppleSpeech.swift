import AVFoundation
import RecorderCore
import Speech

/// The dictation of macOS. It knows one language at a time and does not hear which one it is.
struct AppleSpeech: SpeechEngine {
    static let id = "apple-dictation"

    /// Off in a debug run: the language has to be on this Mac already.
    var mayDownload: Bool

    var isAvailable: Bool { true }

    /// The identifiers of the languages it knows.
    static func languages() async -> [String] { await DictationTranscriber.supportedLocales.map(\.identifier) }

    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech {
        let locale = try await locale(language)
        // The system may not listen when it is told to stop, and the next recording must not wait for it.
        try await Background.whileWanted { try await install(locale, progress) }
        let hasSpaces = SpokenPieces.hasSpaces(locale.language.languageCode?.identifier)
        progress(.transcribing, 0)
        var speech = Speech(model: Self.id)
        for (index, track) in tracks.enumerated() {
            try Task.checkCancellation()
            speech.segments += SpokenPieces.phrases(
                try await read(track.url, locale) { progress(.transcribing, (index * 100 + $0) / tracks.count) }, speaker: track.speaker,
                hasSpaces: hasSpaces
            )
        }
        // Without speech there is no language either.
        if !speech.segments.isEmpty { speech.language = locale.language.languageCode?.identifier }
        return speech
    }

    private func module(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(
            locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange]
        )
    }

    /// The same language for another country is fine, another language is not.
    private func locale(_ chosen: String) async throws -> Locale {
        let wanted = Locale(identifier: chosen.isEmpty ? Locale.preferredLanguages.first ?? Locale.current.identifier : chosen)
        let code = wanted.language.languageCode
        if let found = await DictationTranscriber.supportedLocale(equivalentTo: wanted), found.language.languageCode == code { return found }
        throw SpeechProblem.unknownLanguage(wanted.identifier)
    }

    /// Brings the language unless this Mac has it.
    private func install(_ locale: Locale, _ progress: @escaping SpeechProgress) async throws {
        if !mayDownload {
            // `AssetInventory.status` says "supported" also for a language that is here but not reserved by this app.
            let isHere = await DictationTranscriber.installedLocales.contains { $0.identifier == locale.identifier }
            if !isHere { throw SpeechProblem.missingLanguage(locale.identifier) }
            return
        }
        // An app may hold only a few languages, one of the others makes room.
        let held = await AssetInventory.reservedLocales
        if !held.contains(where: { $0.identifier == locale.identifier }), held.count >= AssetInventory.maximumReservedLocales, let old = held.first {
            await AssetInventory.release(reservedLocale: old)
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module(locale)]) else { return }
        try Task.checkCancellation()
        progress(.downloadingModel, 0)
        let watch = request.progress.observe(\.fractionCompleted) { now, _ in progress(.downloadingModel, Int(now.fractionCompleted * 100)) }
        defer { watch.invalidate() }
        try await withTaskCancellationHandler { try await request.downloadAndInstall() } onCancel: {
            watch.invalidate()
            request.progress.cancel()
        }
    }

    private func read(_ url: URL, _ locale: Locale, progress: @escaping @Sendable (Int) -> Void) async throws -> [SpokenPiece] {
        let samples = try await Background.run { _ in try AudioLoader.samples(url) }
        try Task.checkCancellation()
        // The results of an analysis that gets nothing never end.
        if samples.isEmpty { return [] }
        let parts = SoundParts(samples, rate: PlayedSound.rate), seconds = Double(samples.count) / PlayedSound.rate
        let module = module(locale), hasSpaces = SpokenPieces.hasSpaces(locale.language.languageCode?.identifier)
        let analyzer = SpeechAnalyzer(modules: [module])
        let reader = Task {
            var pieces: [SpokenPiece] = []
            for try await result in module.results where result.isFinal {
                pieces += SpokenPieces.apart(SpokenPieces.withoutPauses(Self.pieces(result, parts)), hasSpaces: hasSpaces)
                let end = parts.time(result.range.end.seconds)
                if end.isFinite, seconds > 0 { progress(min(100, Int(end / seconds * 100))) }
            }
            return pieces
        }
        return try await withTaskCancellationHandler {
            do {
                if let last = try await analyzer.analyzeSequence(PlayedSound(samples: samples, blocks: parts.blocks(of: PlayedSound.size))) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                reader.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
            let pieces = try await reader.value
            try Task.checkCancellation()
            return pieces
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// With the times of the track.
    private static func pieces(_ result: DictationTranscriber.Result, _ parts: SoundParts) -> [SpokenPiece] {
        result.text.runs.map { run in
            let range = run.audioTimeRange ?? result.range
            return SpokenPiece(
                text: String(result.text[run.range].characters), start: parts.time(range.start.seconds), end: parts.time(range.end.seconds)
            )
        }
    }
}

/// The blocks of `SoundParts` as sound, each made only when it is asked for.
private struct PlayedSound: AsyncSequence, Sendable {
    /// What `AudioLoader` gives, and the dictation takes.
    static let rate = 16_000.0
    /// The dictation loses most of the words when it gets the whole track in one buffer.
    static let size = 4096

    var samples: [Float]
    var blocks: [SoundParts.Block]

    func makeAsyncIterator() -> Iterator { Iterator(samples: samples, blocks: blocks[...]) }

    struct Iterator: AsyncIteratorProtocol {
        let samples: [Float]
        var blocks: ArraySlice<SoundParts.Block>

        mutating func next() async throws -> AnalyzerInput? {
            guard let block = blocks.popFirst() else { return nil }
            let count = switch block {
            case .sound(let range): range.count
            case .silence(let count): count
            }
            guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: PlayedSound.rate, channels: 1, interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let data = buffer.int16ChannelData?[0]
            else { throw AudioLoader.Problem.unsupported }
            buffer.frameLength = AVAudioFrameCount(count)
            switch block {
            case .sound(let range):
                for (index, sample) in samples[range].enumerated() { data[index] = Int16(Swift.max(-1, Swift.min(1, sample)) * 32_767) }
            case .silence: data.update(repeating: 0, count: count)
            }
            return AnalyzerInput(buffer: buffer)
        }
    }
}
