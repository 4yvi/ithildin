import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore
import SyncCore

/// A made-up day that answers for all the services. Every button works, nothing outside of the app is touched.
@MainActor
final class DemoWorld {
    /// Sessions of Claude Code that have finished before.
    enum History: String, CaseIterable {
        case none, some
        /// More than the panel has room for, one of them with a long name.
        case many
    }

    /// Another transcript of a recording.
    enum Another: String, CaseIterable {
        case waiting, downloading, transcribing, failed, unfinished, done

        /// How the notch tells about it.
        var state: StateID? {
            switch self {
            case .waiting, .downloading, .transcribing: .trans
            case .done: .ready
            case .failed, .unfinished: nil
            }
        }
    }

    struct Scene: Equatable {
        var states: [StateID] = [.idle]
        /// The minute of the day it begins at.
        var minute = 738
        /// Which event of the day is on the call.
        var meeting = 1
        var country = "NL"
        var access = AccessState.granted
        var isEmptyDay = false
        /// The programs this one is to replace are still there.
        var hasOldPrograms = false
        var hasHooks = true
        var history = History.some
        /// The recordings of the days before have long names and have failed.
        var hasFailedRecordings = false
        /// How many recordings there are.
        var recordings = 13
        /// The sound of all recordings has been deleted.
        var hasNoSound = false
        /// Every recording has transcripts by these models too.
        var versions: [SpeechModel] = []
        /// What has become of the wish for another transcript of the latest one.
        var another: Another?
        /// The download of GigaAM.
        var gigaFiles: SpeechFilesState?
        /// How loud somebody speaks all the time, 0…1. Without both of them they take turns.
        var myVoice, theirVoice: Double?
        /// What the hints are doing. Nil: whatever the states say.
        var hints: DemoHints.Look?
        /// Pictures stand still.
        var isFrozen = false

        init() {}

        init(_ mix: DemoMix) {
            states = mix.states
            minute = mix.minute
            meeting = mix.meeting
        }
    }

    var onChange: () -> Void = {}
    var isRussian = false { didSet { demoHints.begin() } }
    var hintSettings = HintSettings() { didSet { if scene.isFrozen { demoHints.begin() } } }
    private(set) var active: [StateID]
    private(set) var access: AccessState
    let calendar: Calendar
    let scene: Scene
    private let begun = Date()
    private var meeting: Int
    private var recordingSince: Date
    private var transcribed: String?
    private(set) var hookStatus: HookStatus
    private(set) var soundAccess: AccessState
    private(set) var loginState = LoginState.on
    private(set) var dryRunReport: SyncReport?
    private(set) var mirrored: [SyncCopy]?
    private(set) var removal: Removal?
    private(set) var recorderTakeover, syncTakeover: Takeover?
    /// What goes on by itself after "Sync now".
    private var pass: Task<Void, Never>?
    private var isRetrying = false
    private var wish: (id: String, status: AnotherStatus?)?
    /// The notch tells about another transcript, not about a first one.
    private var isAgain = false

    init(_ scene: Scene) {
        self.scene = scene
        active = scene.states
        access = scene.access
        meeting = scene.meeting
        hookStatus = scene.hasHooks ? .installed : .notInstalled
        soundAccess = scene.access
        if scene.hasOldPrograms {
            recorderTakeover = Takeover(app: "Meeting Reporter", isRunning: true)
            syncTakeover = Takeover(app: "CalMirror", isRunning: false)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        self.calendar = calendar
        recordingSince = .distantPast
        recordingSince = now.addingTimeInterval(-Double(recordedSeconds))
        transcribed = "\(scene.states.contains(.rec) ? max(0, meeting - 1) : meeting)"
        if let state = scene.another?.state {
            isAgain = true
            active = [state] + active.filter { $0 != state && $0 != .idle }
        }
    }

    private static func status(_ wish: Another, _ lang: Lang) -> AnotherStatus? {
        let stage: AnotherStatus.Stage? = switch wish {
        case .waiting: .waiting
        case .downloading: .downloading(12)
        case .transcribing: .transcribing(40)
        case .failed: .stopped(Phrase.noSpeechFound(lang))
        case .unfinished: .stopped(nil)
        case .done: nil
        }
        return stage.map { AnotherStatus(model: .apple, stage: $0) }
    }

    private(set) lazy var demoHints: DemoHints = {
        let hints = DemoHints(world: self, look: scene.hints)
        hints.onStates = { [weak self] in self?.setHint($0) }
        return hints
    }()

    lazy var services = Services(
        states: self, claude: self, calendar: self, recorder: self, sync: self, country: DemoCountry(code: scene.country),
        hints: demoHints, login: self, isDemo: true
    )

    /// The settings of someone who has made the first choices already.
    nonisolated static var settings: Settings {
        var settings = Settings()
        (settings.personalCalendarID, settings.workCalendarID) = ("personal", "work")
        settings.enabledParts.insert(.mirror)
        settings.hints.mainFolder = NSHomeDirectory() + "/Projects/moon-base"
        return settings
    }

    /// Friday, 25 December 2026.
    private var midnight: Date { Date(timeIntervalSince1970: 1_798_156_800) }

    /// The moment the scene begins at.
    private var opening: Date { midnight.addingTimeInterval(Double(scene.minute * 60 + (scene.states.contains(.begun) ? 24 : 0))) }

    var now: Date { opening.addingTimeInterval(scene.isFrozen ? 0 : Date().timeIntervalSince(begun)) }

    private var minute: Int { DayTime(now, calendar: calendar).minute }

    /// At the start of the scene: since the beginning of the meeting, or something nice when it has not begun.
    private var recordedSeconds: Int {
        let start = Self.today[meeting].start
        return scene.minute >= start ? max(4, (scene.minute - start) * 60 + 14) : 754
    }

    /// Other states at once, for the measurements.
    func set(_ states: [StateID]) { active = states }

    /// Quietly: `DemoHints` tells about it.
    private func setHint(_ state: StateID?) {
        active = (state.map { [$0] } ?? []) + active.filter { $0.spec.part != .hint && $0 != .idle }
        if active.isEmpty { active = [.idle] }
    }

    func moment(minute: Int) -> Date { midnight.addingTimeInterval(Double(minute * 60)) }

    // MARK: - Events

    private struct Item {
        var start, end: Int
        var en, ru: String
        var source = DayEvent.Source.work
        var people: Int?
        var place: (en: String, ru: String)?
        var link: String?
    }

    private static let today = [
        Item(start: 600, end: 630, en: "Standup", ru: "Планёрка", people: 6, link: "meet.example/standup"),
        Item(start: 750, end: 810, en: "Architecture and release dates review", ru: "Обсуждение архитектуры и сроков релиза",
             people: 6, link: "zoom.example/architecture"),
        Item(start: 795, end: 825, en: "Client demo", ru: "Демо клиенту", people: 4, link: "meet.example/demo"),
        Item(start: 900, end: 945, en: "Call with the designer", ru: "Созвон с дизайнером", people: 2, link: "zoom.example/design"),
        Item(start: 1140, end: 1200, en: "Workout", ru: "Тренировка", source: .personal, place: ("Gym on Fifth", "Зал на Пятой"))
    ]

    private static let tomorrow = [
        Item(start: 660, end: 720, en: "Swimming", ru: "Бассейн", source: .personal, place: ("Lane 3", "Дорожка 3")),
        Item(start: 1080, end: 1200, en: "Dinner with friends", ru: "Ужин у друзей", source: .personal)
    ]

    private static let monday = [
        Item(start: 660, end: 720, en: "Weekly planning", ru: "План на неделю", people: 6, link: "zoom.example/plan"),
        Item(start: 840, end: 870, en: "Release call", ru: "Созвон по релизу", people: 3, link: "meet.example/release")
    ]

    func events(dayOffset: Int) -> [DayEvent] {
        if scene.isEmptyDay || access != .granted { return [] }
        let items = [0: Self.today, 1: Self.tomorrow, 3: Self.monday][dayOffset] ?? []
        return items.enumerated().map { index, item in
            DayEvent(
                id: dayOffset == 0 ? "\(index)" : "\(dayOffset)-\(index)", title: isRussian ? item.ru : item.en,
                start: item.start, end: item.end, source: item.source, attendees: item.people,
                place: item.place.map { isRussian ? $0.ru : $0.en },
                link: item.link.flatMap { URL(string: "https://" + $0) }.map { MeetingLink(url: $0, service: .other) }
            )
        }
    }

    // MARK: - What the buttons lead to

    /// One state gives way to another, the rest stays.
    private func step(from old: StateID, to new: StateID?) {
        if new == .rec && old != .stop { recordingSince = now.addingTimeInterval(-max(4, Double((minute - Self.today[meeting].start) * 60 + 4))) }
        if new == .trans && !isRetrying && !isAgain { transcribed = "\(meeting)" }
        let rest = active.filter { $0 != old && $0 != new && !(new == .rec && $0 == .call) && $0 != .idle }
        active = (new.map { [$0] } ?? []) + rest
        if active.isEmpty { active = [.idle] }
        onChange()
    }

    private func first(of states: StateID...) -> StateID? { active.first(where: states.contains) }
}

extension DemoWorld: StateProviding {
    func secondPassed() {
        if scene.isFrozen { return }
        if active.contains(.last), Self.today.contains(where: { $0.start == minute }) { step(from: .last, to: .begun) }
        if active.contains(.begun), begunIndex == nil { step(from: .begun, to: nil) }
    }

    func open(_ link: URL) {}
}

extension DemoWorld: LoginProviding {
    var loginProblem: String? { nil }
    func readLoginState() {}
    func openLoginSettings() {}

    func setLaunchesAtLogin(_ isOn: Bool) {
        loginState = isOn ? .on : .off
        onChange()
    }
}

extension DemoWorld: ClaudeProviding {
    func connect() throws -> URL? { change(hooksTo: .installed) }
    func disconnect() throws -> URL? { change(hooksTo: .notInstalled) }

    private func change(hooksTo status: HookStatus) -> URL? {
        hookStatus = status
        onChange()
        return nil
    }

    var sessions: [ClaudeSession] {
        let states = Ordering.visible(active, Settings()).filter { $0.spec.part == .claude }
        let known: [StateID: SessionStatus] = [.work: .working, .ask: .waiting, .done: .done, .err: .failed]
        return states.enumerated().map { index, state in
            let request = ClaudeSession.Request(id: "0", question: ShownText("npm run build"), rules: [.init("Bash(npm run build)", .localSettings)])
            let error = isRussian ? "сервер не отвечает" : "the server does not answer"
            var session = ClaudeSession(
                id: "\(index)", project: index == 0 ? "moon-base" : "star-map",
                name: index == 0 ? isRussian ? "Сайт лунной базы" : "Moon base website" : isRussian ? "Карта звёзд" : "Star map",
                host: "example.terminal", status: known[state] ?? .idle,
                steps: ClaudeSession.Steps(done: state == .done ? 7 : 4, total: 7),
                note: state == .err ? error : nil, request: state == .ask ? request : nil, updatedAt: opening.addingTimeInterval(-Double(index)),
                workedAt: opening
            )
            session.isUnseen = state == .done
            return session
        } + finished
    }

    private var finished: [ClaudeSession] {
        let long = isRussian ? "Собрать отчёт за неделю из всех таблиц, писем и заметок и разложить по темам" : "Put the weekly report together from all the tables, letters and notes and sort it by topic"
        let all: [(project: String, name: String, minutes: Double)] = [
            ("moon-base", isRussian ? "Порядок в документации" : "Tidy up the docs", 5),
            ("star-map", scene.history == .many ? long : isRussian ? "Отчёт за неделю" : "Weekly report", 18 * 60 + 13),
            ("moon-base", isRussian ? "Тесты для карты" : "Tests for the map", 2 * 24 * 60)
        ]
        let count = [History.none: 0, .some: 2][scene.history] ?? all.count
        return all.prefix(count).enumerated().map { index, item in
            let moment = opening.addingTimeInterval(-60 * item.minutes)
            var session = ClaudeSession(
                id: "finished \(index)", project: item.project, name: item.name, host: "example.terminal", status: .idle, updatedAt: moment, workedAt: moment
            )
            // The latest one has not been looked at yet.
            session.isUnseen = index == 0
            return session
        }
    }

    func readHookStatus() {}
    func answer(_ decision: PermissionDecision, request: String) { step(from: .ask, to: .work) }

    func openHost(session: String) {
        if session.hasPrefix("finished") { return }
        if let state = first(of: .err, .done, .ask) { step(from: state, to: nil) }
    }
}

extension DemoWorld: CalendarProviding {
    /// The meeting of the last three minutes.
    private var begunIndex: Int? { Self.today.lastIndex { $0.start <= minute && minute < $0.start + 3 } }

    func news(of state: StateID) -> CalendarNews? {
        let events = events(dayOffset: 0)
        guard state == .begun, let begunIndex, events.indices.contains(begunIndex) else { return nil }
        return CalendarNews(event: events[begunIndex], isCalm: active.contains(.rec) || active.contains(.call))
    }

    /// Whoever joins is in a call, and that may be recorded.
    func linkOpened(_ address: String) {
        guard active.contains(.begun), let begunIndex, address.hasSuffix(Self.today[begunIndex].link ?? " ") else { return }
        if active.contains(.rec) { return step(from: .begun, to: nil) }
        meeting = begunIndex
        step(from: .begun, to: .offer)
    }

    func alreadyHere(_ id: String) { step(from: .begun, to: nil) }

    func requestAccess() {
        access = .granted
        onChange()
    }

    func choices(for source: DayEvent.Source) -> [CalendarChoice] {
        if access != .granted { return [] }
        let all = source == .work
            ? [("work", "Work", "Рабочий"), ("team", "Team", "Команда")]
            : [("personal", "Personal", "Личный"), ("family", "Family", "Семья")]
        return all.map { CalendarChoice(id: $0.0, title: isRussian ? $0.2 : $0.1) }
    }
}

extension DemoWorld: RecorderProviding {
    var eventID: String? { "\(meeting)" }

    var phase: RecorderPhase {
        switch first(of: .offer, .stop, .rec, .call) {
        case .offer: .offering
        case .stop: .askingStop(since: recordingSince)
        case .rec: .recording(since: recordingSince)
        case .call: .inCall
        default: .idle
        }
    }

    var recent: [RecordingRow] {
        let events = events(dayOffset: 0)
        let today = events.indices.reversed().compactMap { index -> RecordingRow? in
            let event = events[index], isNewest = event.id == transcribed
            let stage: RecordingRow.Stage = isNewest && active.contains(.trans) && !isRetrying && !isAgain ? .transcribing(0.64) : .ready
            let isDone = event.end <= minute && event.link != nil
            guard isDone || isNewest && !isAgain && first(of: .trans, .ready) != nil else { return nil }
            return RecordingRow(
                id: event.id, title: event.title, eventID: event.id, startedAt: midnight.addingTimeInterval(Double(event.start * 60)),
                minutes: event.end - event.start, stage: stage, hasTranscript: stage == .ready, hasSummary: stage == .ready
            )
        }.sorted { $0.id == transcribed && $1.id != transcribed }
        return Array((today + older).prefix(scene.recordings))
    }

    /// Recordings of the days before.
    private var older: [RecordingRow] {
        let isFailed = scene.hasFailedRecordings
        let long = isRussian ? "Созвон по релизу с командой, дизайнером, клиентом и всеми остальными" : "Release call with the team, the designer, the client and everybody else"
        return [
            RecordingRow(
                id: "release", title: isFailed ? long : isRussian ? "Созвон по релизу" : "Release call",
                startedAt: midnight.addingTimeInterval(-8 * 3600), minutes: 42, stage: isFailed ? .failed("") : .ready,
                hasTranscript: !isFailed, hasSummary: !isFailed
            ),
            RecordingRow(
                id: "call", title: nil, startedAt: midnight.addingTimeInterval(-(48 - 12) * 3600 + 600), minutes: 8,
                stage: isRetrying ? .transcribing(0.64) : .waiting
            )
        ] + longAgo
    }

    private static let topics = [
        ("Weekly planning", "План на неделю"), ("Star map: first look", "Карта звёзд: первый взгляд"),
        ("Interview with a cartographer", "Собеседование с картографом"), ("Budget of the moon base", "Бюджет лунной базы"),
        ("Sync of the calendars", "Синхронизация календарей"), ("Review of the queue", "Разбор очереди"),
        ("Call with the printers", "Созвон с типографией"), ("Spring release", "Весенний релиз"), ("Plans for the year", "Планы на год")
    ]

    /// The same meetings again and again, each time further back. The tenth of them was in another year.
    private var longAgo: [RecordingRow] {
        (0..<scene.recordings).map { index in
            let topic = Self.topics[index % Self.topics.count], days = Double(3 + index * (index + 5) * 3)
            return RecordingRow(
                id: "old \(index)", title: isRussian ? topic.1 : topic.0,
                startedAt: midnight.addingTimeInterval(-days * 86_400 + Double(10 + index % 7) * 3600), minutes: 25 + index % 4 * 10,
                stage: .ready, hasTranscript: true, hasSummary: true
            )
        }
    }

    func canTranscribe(with model: SpeechModel) -> Bool { true }
    func speechFiles(of model: SpeechModel) -> SpeechFilesState? { model == .giga ? scene.gigaFiles : nil }
    var speechLanguages: [String] { ["de_DE", "en_GB", "en_US", "es_ES", "fr_FR", "ru_RU"] }

    func voices() -> Voices { voices(at: Date().timeIntervalSince(begun)) }

    /// I speak, the others answer, and then everybody thinks for a while.
    func voices(at seconds: Double) -> Voices {
        let turn = seconds.truncatingRemainder(dividingBy: 12), takesTurns = scene.myVoice == nil && scene.theirVoice == nil
        let me = takesTurns ? turn < 4.5 ? 0.75 : 0 : scene.myVoice ?? 0
        let others = takesTurns ? (5..<10).contains(turn) ? 0.85 : 0 : scene.theirVoice ?? 0
        return Voices(
            me: LoudnessScale.microphone.amplitude(Self.spoken(me, at: seconds)),
            others: LoudnessScale.call.amplitude(Self.spoken(others, at: seconds + 0.4))
        )
    }

    /// Four or five syllables in a second, some of them stressed. Between them the voice goes down by a third of the scale.
    private static func spoken(_ share: Double, at seconds: Double) -> Double {
        let sound = abs(sin(seconds * 14)), stress = 0.5 + 0.5 * sin(seconds * 5.3)
        return share <= 0 ? 0 : max(0, share - 0.35 * (1 - sound * (0.4 + 0.6 * stress)))
    }

    func start() { step(from: first(of: .offer, .call) ?? .idle, to: .rec) }
    func stop() {
        isAgain = false
        step(from: first(of: .stop, .rec) ?? .rec, to: .trans)
    }

    func declineOffer() { step(from: .offer, to: .call) }
    func keepRecording() { step(from: .stop, to: .rec) }
    func wasOpened(_ id: String) { if active.contains(.ready) { step(from: .ready, to: nil) } }
    func putSummaryOff() { step(from: .ready, to: nil) }

    func another(of id: String) -> AnotherStatus? {
        if let wish { return wish.id == id ? wish.status : nil }
        return id == recent.first?.id ? scene.another.flatMap { Self.status($0, isRussian ? .ru : .en) } : nil
    }

    func transcribeAgain(_ id: String, with model: SpeechModel) -> Bool {
        wish = (id, AnotherStatus(model: model, stage: .transcribing(40)))
        isAgain = true
        step(from: .idle, to: .trans)
        return true
    }

    var transcribedAgain: String? { isAgain && active.contains(.trans) ? wish?.id ?? recent.first?.id : nil }

    var newTranscript: NewTranscript? {
        isAgain && active.contains(.ready) ? recent.first.map { NewTranscript(id: $0.id, model: .apple) } : nil
    }

    func forgetAnother(_ id: String) {
        wish = (id, nil)
        if transcribedAgain != nil { step(from: .trans, to: nil) } else { onChange() }
    }

    func transcribe(_ id: String) {
        (isRetrying, isAgain) = (true, false)
        step(from: .idle, to: .trans)
    }

    func requestSoundAccess() {
        soundAccess = .granted
        onChange()
    }

    var usualFolder: String { NSHomeDirectory() + "/Movies/MeetingReporter" }

    var takeoverPlan: RecorderTakeoverPlan? { recorderTakeover == nil ? nil : RecorderTakeoverPlan(keepAudioDays: 30, losingSound: 2) }
    func planTakeover() { onChange() }

    func takeOverRecording() {
        recorderTakeover = nil
        onChange()
    }
}

extension DemoWorld: SyncProviding {
    var state: SyncState { active.contains(.sync) ? .running(done: 2, total: 5) : .idle }
    var lastReport: SyncReport? { SyncReport(added: 3, removed: 1) }
    var personalName: String { isRussian ? "Личный" : "Personal" }
    var workName: String { isRussian ? "Рабочий" : "Work" }

    /// The same as the last real pass: three to add, one to remove.
    func syncNow(dryRun: Bool) {
        if dryRun {
            dryRunReport = SyncReport(added: 3, removed: 1)
            return onChange()
        }
        pass?.cancel()
        step(from: .synced, to: .sync)
        pass = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { self?.step(from: .sync, to: .synced) }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.step(from: .synced, to: nil) }
        }
    }

    var problem: String? { nil }
    var otherCount: Int { 0 }
    var leftCopies: [SyncCopy] { [] }

    func findMirrored() {
        let start = calendar.startOfDay(for: now)
        mirrored = removal != nil ? [] : (0..<14).compactMap { index in
            let date = start.addingTimeInterval(Double(86400 * (index / 3) + 3600 * (9 + index % 3 * 3)))
            return SyncCopy(event: CalendarEvent(
                id: "copy-\(index)", key: "copy-\(index)", title: Phrase.busy(isRussian ? .ru : .en), start: date, end: date.addingTimeInterval(1800),
                notes: "[calmirror:p2c:0123456789abcdef]"
            ), in: "work")
        }
        onChange()
    }

    func allowBlocked() {}

    func remove(_ copies: [SyncCopy]) -> Bool {
        (mirrored, removal) = ([], Removal(removed: copies.count))
        onChange()
        return true
    }

    func takeOverSync() {
        syncTakeover = nil
        onChange()
    }
}

/// The other half of the world: two providers have a `state` of their own type.
@MainActor
final class DemoCountry: CountryProviding {
    var onChange: () -> Void = {}
    let state: CountryState
    let otherProgram: String? = nil

    init(code: String) {
        state = .known(code: code, ip: "203.0.113.42", previous: code == "DE" ? "NL" : "DE", changedAt: nil)
    }
}
