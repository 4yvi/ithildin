import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// Writes the recordings down, one after another: first the transcript, then the summary.
@MainActor
final class Transcriber {
    let runID = UUID().uuidString
    /// How far each recording is that this app has worked on since its start. Newer than the files.
    private(set) var live: [String: TranscriptionStatus] = [:]
    var onChange: () -> Void = {}
    /// The recording is written down.
    var onFinished: (String) -> Void = { _ in }
    var language: () -> Lang = { .en }
    var writesSummary: () -> Bool = { true }
    /// Asked once for each recording, when its turn has come: a change in the middle is for the next one.
    var choice: () -> SpeechChoice = { SpeechChoice() }
    /// The chosen model is not here, so recordings wait for another choice.
    var onWaiting: () -> Void = {}

    private let engines: any TextEngines
    private var queue: [URL] = []
    /// The owner wants another try, whatever the settings say about summaries.
    private var wantsSummary: Set<String> = []
    private var current: (folder: URL, task: Task<Void, Never>)?

    init(engines: any TextEngines) { self.engines = engines }

    var isWorking: Bool { live.values.contains { $0.isActive } }
    /// The one that is being written down right now.
    var currentName: String? { current?.folder.lastPathComponent }

    func isBusy(_ name: String) -> Bool { live[name]?.isActive == true }

    /// `isAsked`: the owner has pressed the button, so it goes first and all earlier failures are forgotten.
    func enqueue(_ folder: URL, isAsked: Bool = false) {
        let name = folder.lastPathComponent
        if isBusy(name) {
            if isAsked, let index = queue.firstIndex(of: folder) { queue.swapAt(0, index) }
            return
        }
        let last = SessionStore.status(in: folder), before = isAsked ? 0 : last?.attempts ?? 0
        if isAsked && last?.state == .done && last?.error != nil { wantsSummary.insert(name) }
        set(folder, TranscriptionStatus(state: .queued, runID: runID, attempts: before + 1))
        if isAsked { queue.insert(folder, at: 0) } else { queue.append(folder) }
        next()
    }

    /// Lets go of everything. Whoever looks at the recordings next, here or in Meeting Reporter, begins them anew.
    func cancelAll() {
        let folders = (current.map { [$0.folder] } ?? []) + queue
        queue = []
        current?.task.cancel()
        for folder in folders {
            live[folder.lastPathComponent] = nil
            SessionStore.write(TranscriptionStatus(state: .queued), in: folder)
        }
        if !folders.isEmpty { onChange() }
    }

    /// The same at the end of the app.
    func stopNow() {
        cancelAll()
        engines.settle()
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let folder = queue.removeFirst()
        current = (folder, Task { [weak self] in
            await self?.work(on: folder)
            self?.current = nil
            self?.onChange()
            self?.next()
        })
    }

    private func set(_ folder: URL, _ status: TranscriptionStatus) {
        live[folder.lastPathComponent] = status
        SessionStore.write(status, in: folder)
        onChange()
    }

    private func update(_ folder: URL, _ state: TranscriptionState, _ progress: Int, error: String? = nil) {
        // Let go of in the meantime.
        guard var status = live[folder.lastPathComponent] else { return }
        if status.state == state && status.progress == progress && error == nil { return }
        status.state = state
        status.progress = min(100, max(0, progress))
        status.updatedAt = Date()
        status.error = error
        set(folder, status)
    }

    // MARK: - One recording

    private func work(on folder: URL) async {
        let name = folder.lastPathComponent
        do {
            let lines = try await transcript(folder, choice())
            try Task.checkCancellation()
            let wantsSummary = wantsSummary.remove(name) != nil || writesSummary()
            var problem: String?
            if wantsSummary && !lines.isEmpty && !SessionStore.hasText(SessionStore.summaryFile, in: folder) {
                // The transcript is what counts, and it is there.
                do { try await summarize(folder, lines) } catch { problem = error.localizedDescription }
            }
            try Task.checkCancellation()
            update(folder, .done, 100, error: problem)
            onFinished(name)
        } catch is NoModel {
            if !Task.isCancelled { putBack(folder) }
        } catch {
            let text = (error as? SpeechProblem)?.text(language()) ?? error.localizedDescription
            if !Task.isCancelled { update(folder, .failed, live[name]?.progress ?? 0, error: text) }
        }
    }

    /// It has not been tried, so this does not count as an attempt.
    private func putBack(_ folder: URL) {
        let attempts = live.removeValue(forKey: folder.lastPathComponent)?.attempts ?? 1
        SessionStore.write(TranscriptionStatus(state: .queued, attempts: attempts - 1), in: folder)
        onWaiting()
    }

    /// The report comes from another thread, sometimes after the work it is about.
    private func reporter(_ folder: URL) -> @Sendable (TranscriptionState, Int) -> Void {
        { [weak self] state, percent in
            Task { @MainActor in
                guard let self, self.current?.folder == folder, let now = self.live[folder.lastPathComponent], now.isActive,
                      state != now.state || percent > now.progress, now.state != .summarizing || state == .summarizing else { return }
                self.update(folder, state, percent)
            }
        }
    }

    private func transcript(_ folder: URL, _ choice: SpeechChoice) async throws -> [String] {
        let file = folder.appendingPathComponent(SessionStore.transcriptFile)
        if SessionStore.hasText(SessionStore.transcriptFile, in: folder) {
            return try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").filter { $0.hasPrefix("[") }
        }
        let tracks = RetentionPolicy.audioFiles.filter { (SessionStore.size(of: $0, in: folder) ?? 0) >= SessionScanner.minTrackBytes }
        guard !tracks.isEmpty else { throw Problem(text: Phrase.noSoundRecorded(language())) }
        guard engines.canTranscribe(with: choice.model) else { throw NoModel() }
        let speech = try await engines.transcribe(folder, tracks: tracks, with: choice, progress: reporter(folder))
        try Task.checkCancellation()
        let merged = TranscriptMerger.merge(speech.segments, hasInventions: speech.hasInventions), lang = language()
        let header = header(folder, Phrase.transcript, language: speech.language, model: speech.model)
        let text = TranscriptMerger.markdown(merged, header: header) + (merged.isEmpty ? "\n_\(Phrase.noSpeechFound(lang))_\n" : "")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return TranscriptMerger.lines(merged, header: header)
    }

    private func summarize(_ folder: URL, _ lines: [String]) async throws {
        let body = try await engines.summarize(lines, progress: reporter(folder))
        try Task.checkCancellation()
        let title = header(folder, Phrase.summary, language: nil, model: ModelCatalog.summarizer.id).title
        let text = "# \(title)\n\n\(body)\n\n---\n*\(Phrase.writtenByModel(language())) \(ModelCatalog.summarizer.id)*\n"
        try text.write(to: folder.appendingPathComponent(SessionStore.summaryFile), atomically: true, encoding: .utf8)
    }

    private func header(_ folder: URL, _ kind: Phrase, language spoken: String?, model: String) -> TranscriptHeader {
        let manifest = SessionStore.manifest(in: folder), lang = language()
        let title = manifest?.eventTitle ?? manifest?.appName ?? Phrase.callWithoutAnEvent(lang)
        return TranscriptHeader(
            title: "\(kind(lang)): \(title)", startedAt: manifest?.startedAt ?? Date(), duration: manifest?.duration,
            language: spoken, model: model, meLabel: Phrase.me(lang), othersLabel: Phrase.others(lang)
        )
    }

    private struct NoModel: Error {}

    private struct Problem: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }
}
