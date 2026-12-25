import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import NotchCore
import RecorderCore
import SyncCore

/// A made-up day that answers for all the services. Every button works, nothing outside of the app is touched.
@MainActor
final class DemoWorld {
    struct Scene: Equatable {
        var states: [StateID] = [.idle]
        /// The minute of the day it begins at.
        var minute = 738
        /// Which event of the day is on the call.
        var meeting = 1
        var country = "NL"
        var access = AccessState.granted
        var isEmptyDay = false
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
    var isRussian = false
    private(set) var active: [StateID]
    private(set) var access: AccessState
    let calendar: Calendar
    private let scene: Scene
    private let begun = Date()
    private var meeting: Int
    private var recordingSince: Date
    private var transcribed: String?

    init(_ scene: Scene) {
        self.scene = scene
        active = scene.states
        access = scene.access
        meeting = scene.meeting
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        self.calendar = calendar
        recordingSince = .distantPast
        recordingSince = now.addingTimeInterval(-Double(recordedSeconds))
        transcribed = "\(scene.states.contains(.rec) ? max(0, meeting - 1) : meeting)"
    }

    lazy var services = Services(
        states: self, claude: self, calendar: self, recorder: self, sync: self, country: DemoCountry(code: scene.country)
    )

    /// Friday, 25 December 2026.
    private var midnight: Date { Date(timeIntervalSince1970: 1_798_156_800) }

    var now: Date { midnight.addingTimeInterval(Double(scene.minute * 60) + (scene.isFrozen ? 0 : Date().timeIntervalSince(begun))) }

    private var minute: Int { DayTime(now, calendar: calendar).minute }

    /// At the start of the scene: since the beginning of the meeting, or something nice when it has not begun.
    private var recordedSeconds: Int {
        let start = Self.today[meeting].start
        return scene.minute >= start ? max(4, (scene.minute - start) * 60 + 14) : 754
    }

    /// Other states at once, for the measurements.
    func set(_ states: [StateID]) { active = states }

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
        if new == .trans { transcribed = "\(meeting)" }
        let rest = active.filter { $0 != old && $0 != new && !(new == .rec && $0 == .call) && $0 != .idle }
        active = (new.map { [$0] } ?? []) + rest
        if active.isEmpty { active = [.idle] }
        onChange()
    }

    private func first(of states: StateID...) -> StateID? { active.first(where: states.contains) }
}

extension DemoWorld: StateProviding {
    func secondPassed() {
        guard active.contains(.last), !scene.isFrozen else { return }
        let time = DayTime(now, calendar: calendar)
        // The meeting has begun.
        guard let index = Self.today.firstIndex(where: { $0.start == time.minute }) else { return }
        if active.contains(.rec) { return step(from: .last, to: .also) }
        meeting = index
        step(from: .last, to: Self.today[index].link == nil ? nil : .offer)
    }

    func open(_ link: URL) {}
}

extension DemoWorld: ClaudeProviding {
    var hookStatus: HookStatus { .installed }

    var sessions: [ClaudeSession] {
        let states = Ordering.visible(active, Settings()).filter { $0.spec.part == .claude }
        let known: [StateID: SessionStatus] = [.work: .working, .ask: .waiting, .done: .done, .err: .failed]
        return (states.isEmpty ? [.idle] : states).enumerated().map { index, state in
            let error = isRussian ? "сервер не отвечает" : "the server does not answer"
            return ClaudeSession(
                id: "\(index)", project: index == 0 ? "moon-base" : "star-map", host: "example.narsil", status: known[state] ?? .idle,
                steps: ClaudeSession.Steps(done: state == .done ? 7 : 4, total: 7),
                note: state == .ask ? "npm run build" : state == .err ? error : nil, canAllowAlways: true,
                updatedAt: midnight.addingTimeInterval(-Double(index))
            )
        }
    }

    func answer(_ decision: PermissionDecision, session: String) { step(from: .ask, to: .work) }

    func openHost(session: String) {
        if let state = first(of: .err, .done, .ask) { step(from: state, to: nil) }
    }
}

extension DemoWorld: CalendarProviding {
    func requestAccess() {
        access = .granted
        onChange()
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
        return events.indices.reversed().compactMap { index -> RecordingRow? in
            let event = events[index], isNewest = event.id == transcribed
            let stage: RecordingRow.Stage = isNewest && active.contains(.trans) ? .transcribing(0.64) : .ready
            let isDone = event.end <= minute && event.link != nil
            guard isDone || isNewest && first(of: .trans, .ready) != nil else { return nil }
            return RecordingRow(
                id: event.id, title: event.title, eventID: event.id, startedAt: midnight.addingTimeInterval(Double(event.start * 60)),
                minutes: event.end - event.start, stage: stage
            )
        }.sorted { $0.id == transcribed && $1.id != transcribed }
    }

    func start() { step(from: first(of: .offer, .call) ?? .idle, to: .rec) }
    func stop() { step(from: first(of: .stop, .rec) ?? .rec, to: .trans) }
    func declineOffer() { step(from: .offer, to: .call) }
    func keepRecording() { step(from: .stop, to: .rec) }
    func openSummary(_ id: String) { if active.contains(.ready) { step(from: .ready, to: nil) } }
    func putSummaryOff() { step(from: .ready, to: nil) }
}

extension DemoWorld: SyncProviding {
    var state: SyncState { active.contains(.sync) ? .running(done: 2, total: 5) : .idle }
    var lastReport: SyncReport? { SyncReport(added: 3, removed: 1) }
    var personalName: String { isRussian ? "Личный" : "Personal" }
    var workName: String { isRussian ? "Рабочий" : "Work" }
    func syncNow(dryRun: Bool) {}
    func removeAllMirrors() {}
}

/// The other half of the world: two providers have a `state` of their own type.
@MainActor
final class DemoCountry: CountryProviding {
    var onChange: () -> Void = {}
    let state: CountryState

    init(code: String) {
        state = .known(code: code, ip: "203.0.113.42", previous: code == "DE" ? "NL" : "DE", changedAt: nil)
    }
}
