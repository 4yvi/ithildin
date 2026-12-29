import AppKit
import IthildinKit
import NotchCore
import RecorderCore
import SwiftUI

/// One recording in the window with its texts.
@MainActor @Observable
final class ReaderModel {
    /// A text that is ready to be shown. It is never changed, so it may come from another thread.
    struct Page: @unchecked Sendable {
        var source: String
        var isWhole: Bool
        var text: NSAttributedString
    }

    private enum Reading: Sendable {
        case page(Page)
        case nothing, unreadable
    }

    /// Instead of a text: why there is none and what can be done.
    struct Message: Equatable {
        var title: String
        var detail: String?
        var button: Phrase?
    }

    enum Content {
        case page(Page)
        case message(Message)
    }

    /// What decides which files there are. Progress does not.
    private struct Files: Equatable {
        var hasSummary = false, hasTranscript = false, isReady = false
        /// Whether another transcript is on its way.
        var isWorking = false
    }

    /// One of the texts. `model`: whose transcript, nil for the first one.
    private struct Place: Hashable {
        var text: RecordingText
        var model: SpeechModel?
    }

    /// More of it is not laid out. That is a hundred hours of talk.
    static let limit = 8_000_000
    /// A file of ours is never that long. Copying it would only take the memory away.
    static let copyLimit = 200_000_000
    static let copiedTime = Duration.seconds(1.8)

    private(set) var id: String?
    private(set) var tab = RecordingText.summary
    /// Whose transcript is shown. Nil is the first one.
    private(set) var version: SpeechModel?
    private(set) var another: AnotherStatus?
    private(set) var lang: Lang
    private(set) var row: RecordingRow?
    private(set) var facts: RecordingFacts?
    private(set) var isGone = false
    /// Under the tabs, after a button.
    private(set) var notice: String?
    /// For a moment after it has been copied.
    private(set) var copied: RecordingText?
    private var readings: [Place: Reading] = [:]

    @ObservationIgnored private let island: IslandModel
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private var files = Files()
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var copying: Task<Void, Never>?

    init(island: IslandModel, pasteboard: NSPasteboard = .general) {
        self.island = island
        self.pasteboard = pasteboard
        lang = island.settings.language
    }

    private var recorder: any RecorderProviding { island.services.recorder }

    // MARK: - What is shown

    /// `model`: the transcript by it. Without one the window stays with the transcript it has shown.
    func open(_ text: RecordingText, of id: String, by model: SpeechModel? = nil) {
        if id != self.id {
            copying?.cancel()
            (self.id, row, facts, isGone, readings, copied) = (id, nil, nil, false, [:], nil)
            (version, another) = (nil, nil)
        }
        show(text)
        if let model { choose(model) }
        refresh()
        reload()
    }

    func show(_ text: RecordingText) { (tab, notice) = (text, nil) }

    func choose(_ version: SpeechModel?) { (self.version, notice, copied) = (version, nil, nil) }

    private var place: Place { Place(text: tab, model: tab == .transcript ? version : nil) }

    /// The recorder or the settings have changed. Called often, so it reads only when there may be another file.
    func refresh() {
        if lang != island.settings.language { lang = island.settings.language }
        guard let id else { return }
        let new = recorder.recent.first { $0.id == id }
        if new != row { row = new }
        let other = recorder.another(of: id)
        if other != another { another = other }
        var now = new.map { Files(hasSummary: $0.hasSummary, hasTranscript: $0.hasTranscript, isReady: $0.stage == .ready) } ?? Files()
        now.isWorking = other?.isActive == true
        if now == files { return }
        files = now
        reload()
    }

    /// Looks at the folder again. A text that is still the same keeps its place in the window.
    func reload() {
        guard let id else { return }
        loading?.cancel()
        let recorder = recorder, shown = place
        loading = Task { [weak self] in
            let facts = await recorder.facts(of: id)
            if Task.isCancelled { return }
            self?.received(facts)
            let all = RecordingText.allCases.map { Place(text: $0) }
                + (facts?.versions ?? []).filter { !$0.isFirst }.map { Place(text: .transcript, model: $0.model) }
            // What is on the screen comes first.
            for place in all.filter({ $0 == shown }) + all.filter({ $0 != shown }) {
                let content = facts == nil ? .nothing : await recorder.read(place.text, by: place.model, of: id, limit: Self.limit)
                let reading = await Self.prepare(content, before: self?.page(place))
                if Task.isCancelled { return }
                self?.readings[place] = reading
            }
            self?.loading = nil
        }
    }

    var isLoading: Bool { loading != nil }

    private func received(_ facts: RecordingFacts?) {
        var facts = facts
        // What is on its way has its request in the folder too.
        if another?.isActive == true { facts?.request = nil }
        // Its file is gone.
        if let version, let facts, !facts.versions.contains(where: { $0.author == version }) { choose(nil) }
        if facts != self.facts { self.facts = facts }
        if isGone != (facts == nil) { isGone = facts == nil }
    }

    private nonisolated static func prepare(_ content: RecordingContent, before: Page?) async -> Reading {
        switch content {
        case .nothing: return .nothing
        case .unreadable: return .unreadable
        case .text(let source, _) where source.allSatisfy(\.isWhitespace): return .nothing
        case .text(let source, let isWhole):
            return await Task.detached(priority: .userInitiated) {
                if let before, before.source == source { return .page(before) }
                return .page(Page(source: source, isWhole: isWhole, text: ReaderStyle.text(Markdown.blocks(source))))
            }.value
        }
    }

    private func page(_ place: Place) -> Page? { if case .page(let page) = readings[place] { page } else { nil } }

    var content: Content {
        if isGone { return .message(Message(title: Phrase.recordingIsGone(lang))) }
        return switch readings[place] {
        case .page(let page): .page(page)
        case .unreadable: .message(Message(title: Phrase.textUnreadable(lang)))
        case .nothing: .message(whyNothing)
        case nil: .message(Message(title: Phrase.openingText(lang)))
        }
    }

    private var whyNothing: Message {
        let isSummary = tab == .summary
        let notYet = (isSummary ? Phrase.noSummaryYet : .noTranscriptYet)(lang), none = (isSummary ? Phrase.noSummaryThere : .noTranscriptThere)(lang)
        switch row?.stage {
        case nil: return Message(title: none)
        case .waiting: return Message(title: notYet, detail: sentence(Phrase.waitsForItsTurn(lang)), button: .transcribe)
        case .transcribing(let progress):
            let isWritten = row?.hasTranscript == true
            let step = isWritten ? Phrase.summarizingNow(lang) : Phrase.transcribingNow(lang) + " \(Int((progress * 100).rounded()))%"
            return Message(title: notYet, detail: sentence(step))
        case .failed(let why):
            return Message(title: Phrase.transcriptionFailed(lang), detail: why.isEmpty ? nil : ReadableText.line(why), button: .transcribe)
        case .ready:
            let problem = isSummary ? row?.summaryProblem : nil, hasSound = facts?.tracks.isEmpty == false
            return Message(
                title: none, detail: problem.map(ReadableText.line),
                button: problem != nil ? .writeSummaryAgain : !isSummary && hasSound ? .transcribe : nil
            )
        }
    }

    private func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    // MARK: - Other transcripts

    /// Only a recording that is done has them.
    var hasVersions: Bool { !isGone && row?.stage == .ready && facts?.versions.first?.isFirst == true }

    /// Whose they are, the first one first.
    var versions: [(value: SpeechModel?, title: String)] {
        (facts?.versions ?? []).map { version in
            let name = version.model?.title
            return (version.author, version.isFirst ? [Phrase.firstTranscript(lang), name].compactMap(\.self).joined(separator: ": ") : name ?? "")
        }
    }

    var models: [(value: SpeechModel, title: String, isPossible: Bool)] {
        let used = facts?.versions.compactMap(\.model) ?? []
        return SpeechModel.allCases.map { model in
            let isHere = recorder.canTranscribe(with: model), language = island.settings.speechLanguage
            var words = [model.title]
            if !isHere { words.append(Phrase.notInThisBuild(lang)) }
            // It has to be told, and would write nonsense about a call in another one.
            if model == .apple && isHere { words.append(language.isEmpty ? Phrase.systemLanguage(lang).lowercased() : Formatters(lang).language(language)) }
            if used.contains(model) { words.append(Phrase.alreadyUsed(lang)) }
            return (model, words.joined(separator: ", "), isHere)
        }
    }

    /// Why no other transcript can be made.
    var gap: String? { facts?.soundGap?.phrase(lang) }

    /// What has become of the last wish, also one from before the start of the app.
    var wish: AnotherStatus? { another ?? facts?.request.map { AnotherStatus(model: $0.model, stage: .stopped($0.error)) } }

    var wishText: String? {
        wish.map { wish in
            let words = Formatters(lang), name = wish.model.title
            return switch wish.stage {
            case .waiting: name + ": " + Phrase.waitsForItsTurn(lang)
            case .downloading(let percent): words.downloading(name, percent)
            case .transcribing(let percent): words.transcribing(name, percent)
            case .stopped(let why): [words.notFinished(name), why.map(ReadableText.line)].compactMap(\.self).joined(separator: " ")
            }
        }
    }

    func transcribeAgain(with model: SpeechModel) {
        guard let id else { return }
        notice = recorder.transcribeAgain(id, with: model) ? nil : Phrase.againNotNow(lang)
        refresh()
    }

    func forgetAnother() {
        guard let id else { return }
        recorder.forgetAnother(id)
        facts?.request = nil
        refresh()
    }

    // MARK: - Words around it

    var title: String {
        let title = ReadableText.line(facts?.title ?? row?.title ?? "")
        return title.isEmpty ? Phrase.callWithoutAnEvent(lang) : title
    }

    /// The day, the time and how long it was.
    var detail: String {
        guard let start = facts?.startedAt ?? row?.startedAt, let minutes = facts?.minutes ?? row?.minutes else { return "" }
        let states = island.services.states
        return Formatters(lang).recorded(start, minutes: minutes, now: states.now, calendar: states.calendar)
    }

    /// Why neither side can be heard. Nil when the line above the transcript says it already.
    var silence: String? {
        guard facts != nil, let mine = silence(.me), mine == silence(.others) else { return nil }
        return hasVersions && tab == .transcript && gap != nil ? nil : mine
    }

    /// Why a button for the sound sleeps.
    func silence(_ side: Speaker) -> String? {
        guard let facts else { return Phrase.noSound(lang) }
        return facts.tracks.contains(side) ? nil : (facts.isSoundDeleted ? Phrase.soundDeleted : .noSound)(lang)
    }

    // MARK: - Buttons

    var canCopy: Bool { !isGone && page(place) != nil }

    /// Takes the file as it is, not what is on the screen: that is laid out and may be only its beginning.
    func copyAll() {
        guard let id, canCopy else { return }
        let place = place, recorder = recorder
        copying?.cancel()
        (notice, copied) = (nil, nil)
        copying = Task { [weak self] in
            let content = await recorder.read(place.text, by: place.model, of: id, limit: Self.copyLimit)
            guard let self, !Task.isCancelled else { return }
            guard case .text(let source, isWhole: true) = content else {
                notice = Phrase.copyFailed(lang)
                return
            }
            pasteboard.clearContents()
            pasteboard.setString(source, forType: .string)
            copied = place.text
            AccessibilityNotification.Announcement(Phrase.copied(lang)).post()
            try? await Task.sleep(for: Self.copiedTime)
            if !Task.isCancelled { copied = nil }
        }
    }

    func transcribe() {
        guard let id else { return }
        let before = row
        notice = nil
        recorder.transcribe(id)
        refresh()
        // Nothing has happened, and the recorder knows why.
        if row == before { notice = recorder.recorderNote?(lang) }
    }

    func play(_ side: Speaker) {
        guard let id else { return }
        // Deleted in the meantime.
        if !recorder.play(side, of: id) { reload() }
    }

    func openFolder() {
        if let id { recorder.showInFinder(id, tab, by: place.model) }
    }

    /// The window is closed: nothing of the talk stays in the memory.
    func close() {
        loading?.cancel()
        copying?.cancel()
        (loading, id, row, facts, readings, notice, copied, files) = (nil, nil, nil, nil, [:], nil, nil, Files())
        (version, another) = (nil, nil)
    }
}
