import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// Writes the recordings down, one after another: first the transcript, then the summary. Another transcript of a recording
/// that is done waits until there is nothing else to do, and changes nothing about that recording.
@MainActor
final class Transcriber {
    let runID = UUID().uuidString
    /// How far each recording is that this app has worked on since its start. Newer than the files.
    private(set) var live: [String: TranscriptionStatus] = [:]
    var onChange: () -> Void = {}
    /// The recording is written down.
    var onFinished: (String) -> Void = { _ in }
    /// Another transcript of a recording is there, by this model.
    var onAnother: (String, SpeechModel) -> Void = { _, _ in }
    var language: () -> Lang = { .en }
    var writesSummary: () -> Bool = { true }
    /// Asked once for each recording, when its turn has come: a change in the middle is for the next one.
    var choice: () -> SpeechChoice = { SpeechChoice() }
    /// The chosen model is not here, so recordings wait for it or for another choice.
    var onWaiting: () -> Void = {}

    private let engines: any TextEngines
    private var queue: [URL] = []
    /// The owner wants another try, whatever the settings say about summaries.
    private var wantsSummary: Set<String> = []
    private var current: (folder: URL, another: Another?, task: Task<Void, Never>)?
    private var others: [Another] = []
    /// What the models need from the network.
    let files: SpeechFiles
    /// Keeps the sound that other transcripts need.
    let hold = SoundHold()
    private var asked: [String: (job: UUID, status: AnotherStatus)] = [:]

    /// One more transcript. Begun anew it is a new job, so nobody hears what is left of the old one.
    private struct Another {
        let id = UUID()
        var folder: URL
        var choice: SpeechChoice
        var name: String { folder.lastPathComponent }
    }

    init(engines: any TextEngines) { (self.engines, files) = (engines, SpeechFiles(engines: engines)) }

    var isWorking: Bool { live.values.contains { $0.isActive } }
    /// Another transcript is work too.
    var isBusy: Bool { isWorking || asked.values.contains { $0.status.isActive } }
    /// The one that is being written down right now. Another transcript is no news about a recording.
    var currentName: String? { current.flatMap { $0.another == nil ? $0.folder.lastPathComponent : nil } }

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
        stepAside()
        next()
    }

    // MARK: - Another transcript

    /// The recording whose other transcript is on its way: the one that is worked on, then the next. Nil while a recording is
    /// written down for the first time: that one comes first.
    var anotherName: String? {
        if isWorking { return nil }
        let names = [current?.another?.name].compactMap(\.self) + others.map(\.name)
        return names.first { asked[$0]?.status.isActive == true }
    }

    /// How far another transcript is that was asked for since the start of the app.
    var another: [String: AnotherStatus] { asked.mapValues(\.status) }

    func enqueueAnother(_ folder: URL, _ choice: SpeechChoice) {
        let job = Another(folder: folder, choice: choice)
        if asked[job.name]?.status.isActive == true { return }
        do { try SessionStore.write(AnotherRequest(model: choice.model), in: folder) } catch {
            return tell(job, .stopped(error.localizedDescription))
        }
        hold.hold(job.name)
        others.append(job)
        tell(job, .waiting)
        next()
    }

    /// The owner does not want it any more, or has read why there is none.
    func forgetAnother(_ folder: URL) {
        let name = folder.lastPathComponent
        others.removeAll { $0.name == name }
        if current?.another?.name == name { current?.task.cancel() }
        SessionStore.removeRequest(in: folder)
        asked[name] = nil
        hold.release(name)
        onChange()
    }

    /// A new meeting does not wait: what has been done of another transcript is given up, and it begins anew after that.
    private func stepAside() {
        guard let current, let old = current.another, let now = asked[old.name], now.job == old.id, now.status.isActive else { return }
        let job = Another(folder: old.folder, choice: old.choice)
        others.insert(job, at: 0)
        current.task.cancel()
        tell(job, .waiting)
    }

    private func tell(_ job: Another, _ stage: AnotherStatus.Stage) {
        asked[job.name] = (job.id, AnotherStatus(model: job.choice.model, stage: stage))
        onChange()
    }

    private func work(on job: Another) async {
        let folder = job.folder, lang = language()
        do {
            if let gap = SessionStore.soundGap(in: folder) { throw Problem(text: gap.phrase(lang)) }
            guard engines.canTranscribe(with: job.choice.model) else { throw Problem(text: Phrase.modelNotHere(lang)) }
            try await files.wait(for: job.choice.model) { heard(job, .downloadingModel, $0) }
            let speech = try await engines.transcribe(folder, tracks: tracks(folder), with: job.choice) { [weak self] state, percent in
                Task { @MainActor in self?.heard(job, state, percent) }
            }
            try Task.checkCancellation()
            let written = written(folder, speech)
            if written.lines.isEmpty { throw Problem(text: Phrase.noSpeechFound(lang)) }
            // A whole file takes the place of the old one, or none does.
            let file = folder.appendingPathComponent(SessionStore.transcriptFile(by: job.choice.model))
            try written.text.write(to: file, atomically: true, encoding: .utf8)
            SessionStore.removeRequest(in: folder)
            asked[job.name] = nil
            onAnother(job.name, job.choice.model)
        } catch {
            // Whoever has cancelled it has seen to the rest.
            if Task.isCancelled { return }
            let why = (error as? SpeechProblem)?.text(lang) ?? error.localizedDescription
            try? SessionStore.write(AnotherRequest(model: job.choice.model, error: why), in: folder)
            asked[job.name]?.status.stage = .stopped(why)
        }
        hold.release(job.name)
        onChange()
    }

    /// The report comes from another thread, sometimes after the work it is about.
    private func heard(_ job: Another, _ state: TranscriptionState, _ percent: Int) {
        guard let now = asked[job.name], now.job == job.id, now.status.isActive else { return }
        let percent = min(100, max(0, percent)), stage: AnotherStatus.Stage
        switch (state, now.status.stage) {
        case (.downloadingModel, .transcribing): return
        case (.downloadingModel, .downloading(let before)): stage = .downloading(max(before, percent))
        case (.downloadingModel, _): stage = .downloading(percent)
        case (_, .transcribing(let before)): stage = .transcribing(max(before, percent))
        default: stage = .transcribing(percent)
        }
        if stage != now.status.stage { tell(job, stage) }
    }

    // MARK: - One after another

    /// Lets go of everything. Whoever looks at the recordings next, here or in Meeting Reporter, begins them anew. Another
    /// transcript is not begun by itself: its request stays in the folder, and the window with the texts tells about it.
    func cancelAll() {
        let folders = (current.map { $0.another == nil ? [$0.folder] : [] } ?? []) + queue, given = asked.filter(\.value.status.isActive).keys
        (queue, others) = ([], [])
        for name in given {
            asked[name] = nil
            hold.release(name)
        }
        current?.task.cancel()
        for folder in folders {
            live[folder.lastPathComponent] = nil
            SessionStore.write(TranscriptionStatus(state: .queued), in: folder)
        }
        if !folders.isEmpty || !given.isEmpty { onChange() }
    }

    /// The same at the end of the app.
    func stopNow() {
        cancelAll()
        files.stop()
        engines.settle()
    }

    private func next() {
        guard current == nil, !queue.isEmpty || !others.isEmpty else { return }
        let another = queue.isEmpty ? others.removeFirst() : nil, folder = another?.folder ?? queue.removeFirst()
        current = (folder, another, Task { [weak self] in
            if let another { await self?.work(on: another) } else { await self?.work(on: folder) }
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
        } catch SpeechProblem.notDownloaded {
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
        let tracks = tracks(folder)
        guard !tracks.isEmpty else { throw Problem(text: Phrase.noSoundRecorded(language())) }
        guard engines.canTranscribe(with: choice.model) else { throw NoModel() }
        let report = reporter(folder)
        try await files.wait(for: choice.model) { report(.downloadingModel, $0) }
        let speech = try await engines.transcribe(folder, tracks: tracks, with: choice, progress: report)
        try Task.checkCancellation()
        let written = written(folder, speech)
        try written.text.write(to: file, atomically: true, encoding: .utf8)
        return written.lines
    }

    /// The sides of the call that can be heard.
    private func tracks(_ folder: URL) -> [String] {
        RetentionPolicy.audioFiles.filter { (SessionStore.size(of: $0, in: folder) ?? 0) >= SessionScanner.minTrackBytes }
    }

    /// The whole file, and only what has been said.
    private func written(_ folder: URL, _ speech: Speech) -> (text: String, lines: [String]) {
        let merged = TranscriptMerger.merge(speech.segments, hasInventions: speech.hasInventions)
        let header = header(folder, Phrase.transcript, language: speech.language, model: speech.model)
        let text = TranscriptMerger.markdown(merged, header: header) + (merged.isEmpty ? "\n_\(Phrase.noSpeechFound(language()))_\n" : "")
        return (text, TranscriptMerger.lines(merged, header: header))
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

extension SoundGap {
    /// Why there will be no other transcript.
    var phrase: Phrase {
        switch self {
        case .deleted: .againSoundDeleted
        case .partial: .againSoundPartial
        case .nothing: .againNoSound
        }
    }
}
