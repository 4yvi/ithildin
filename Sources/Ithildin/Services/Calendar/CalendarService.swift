import AppKit
import CalendarCore
import NotchCore
import SyncCore

/// The meetings of the next days. Read when something may have changed, never in a loop: at rest there is one timer for the
/// next beginning, end or midnight.
@MainActor
final class CalendarService: CalendarProviding {
    var onChange: () -> Void = {}
    /// The calendars or the access to them have changed, for the sync.
    var onStoreChange: () -> Void = {}
    /// The recording that is on. Another meeting that begins meanwhile is told about.
    var recording: () -> OngoingCall? = { nil }
    /// The call that is on, recorded or not.
    var call: () -> OngoingCall? = { nil }

    private(set) var access: AccessState
    private(set) var calendars: [CalendarInfo] = []
    /// When to look at the clock again.
    private(set) var nextLook: Date?

    var settings: Settings {
        didSet {
            if Self.pair(settings) != Self.pair(oldValue) { reload() }
            schedule()
        }
    }

    let store: any CalendarStore
    private let clock: WallClock
    /// Without the switches of the settings.
    private var all = Agenda()
    private var loadedDay: Date?
    /// Only the answer to the last question counts.
    private var question = 0
    private var timer: Timer?
    private var settling: Timer?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var toldAbout = Date.distantPast
    /// The meetings the owner is in, with their beginnings.
    private var joined: [String: Date] = [:]
    /// The call that was on when the recorder has told about one the last time.
    private var lastCall: OngoingCall?
    /// Whatever is shorter may have been a voice message.
    static let shortestCall: TimeInterval = 30
    private var isStarted = false

    init(store: any CalendarStore, settings: Settings, clock: WallClock = .live) {
        self.store = store
        self.settings = settings
        self.clock = clock
        access = store.access
    }

    func start() {
        isStarted = true
        store.watch { [weak self] in self?.storeChanged() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didWakeNotification)
        observe(.default, .NSSystemTimeZoneDidChange)
        observe(.default, .NSSystemClockDidChange)
        // The owner may be coming back from the switches of the system.
        observe(.default, NSApplication.didBecomeActiveNotification) { $0.readAccess() }
        reload()
    }

    func stop() {
        isStarted = false
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        for timer in [timer, settling] { timer?.invalidate() }
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (CalendarService) -> Void = { $0.reload() }
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }

    // MARK: - Reading

    /// One change of an account comes as a dozen of notifications.
    private func storeChanged() {
        settling?.invalidate()
        settling = isStarted ? .once(at: Date().addingTimeInterval(0.5)) { [weak self] in
            self?.reload()
            self?.onStoreChange()
        } : nil
    }

    private func readAccess() {
        if store.access == access { return }
        reload()
        onStoreChange()
    }

    private static func pair(_ settings: Settings) -> [String] { [settings.personalCalendarID, settings.workCalendarID] }

    /// The kinds of the calendars to show. Until both are chosen, all of them are shown.
    nonisolated static func kinds(_ calendars: [CalendarInfo], _ settings: Settings) -> [String: DayEvent.Source] {
        let personal = settings.personalCalendarID, work = settings.workCalendarID, hasPair = !personal.isEmpty && !work.isEmpty
        var kinds: [String: DayEvent.Source] = [:]
        for calendar in calendars {
            if calendar.id == work {
                kinds[calendar.id] = .work
            } else if calendar.id == personal {
                kinds[calendar.id] = .personal
            } else if !hasPair {
                kinds[calendar.id] = calendar.isWork ? .work : .personal
            }
        }
        return kinds
    }

    /// Without the copies of the sync, and without what the owner does not go to.
    nonisolated static func meeting(_ event: CalendarEvent, _ source: DayEvent.Source) -> Meeting? {
        if event.isMirror || event.isAllDay || event.isDeclined || event.isCancelled { return nil }
        let place = event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", people = event.attendees ?? 0
        return Meeting(
            id: event.key, title: event.title, start: event.start, end: event.end, source: source,
            attendees: people > 0 ? people : nil, place: place.isEmpty ? nil : place,
            link: MeetingLink.find(url: event.url?.absoluteString, location: event.location, notes: event.notes)
        )
    }

    func reload() {
        let calendar = clock.calendar(), today = calendar.startOfDay(for: clock.now()), store = store, settings = settings
        // As far as the last of the three days goes.
        let last = DayTabs.offsets(today: today, calendar: calendar).max() ?? 2
        let end = calendar.date(byAdding: .day, value: last + 1, to: today) ?? today.addingTimeInterval(Double(last + 1) * 86400)
        question += 1
        let question = question
        loadedDay = today
        guard store.access == .granted else { return apply(.denied, [], Agenda(), question) }
        store.queue.async {
            let calendars = store.calendars(), kinds = Self.kinds(calendars, settings)
            let meetings = calendars.flatMap { calendar -> [Meeting] in
                guard let kind = kinds[calendar.id], let events = try? store.events(in: calendar.id, from: today, to: end) else { return [] }
                return events.compactMap { Self.meeting($0, kind) }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.apply(.granted, calendars, Agenda(meetings), question) } }
        }
    }

    private func apply(_ access: AccessState, _ calendars: [CalendarInfo], _ agenda: Agenda, _ question: Int) {
        if question != self.question { return }
        self.access = access == .granted ? .granted : store.access
        self.calendars = calendars
        all = agenda
        schedule()
        onChange()
    }

    // MARK: - Time

    /// What the owner wants to see.
    private var agenda: Agenda {
        let settings = settings
        return all.filter { $0.source == .work ? settings.showsWork : settings.showsPersonal }
    }

    private func schedule() {
        nextLook = agenda.nextMoment(
            after: clock.now(), warnMinutes: settings.warnMinutes, hasLastMinute: settings.keepsLastMinuteLit, calendar: clock.calendar()
        )
        timer?.invalidate()
        timer = isStarted ? .once(at: nextLook) { [weak self] in self?.look() } : nil
    }

    /// A moment has come.
    func look() {
        if clock.calendar().startOfDay(for: clock.now()) != loadedDay { reload() }
        schedule()
        onChange()
    }

    private var calls: [OngoingCall] { [recording(), call()].compactMap { $0 } }

    /// The setting is for all the time around a beginning.
    private var beginning: Beginning? {
        settings.keepsLastMinuteLit ? agenda.beginning(now: clock.now(), joined: Set(joined.keys), calls: calls) : nil
    }

    /// Another meeting that has begun during the recording. With the light around a beginning that tells about it.
    private var another: Meeting? {
        guard !settings.keepsLastMinuteLit, let recording = recording() else { return nil }
        let other = agenda.begun(after: recording.since, now: clock.now(), except: recording.eventID)
        return other.flatMap { $0.start > toldAbout ? $0 : nil }
    }

    var states: [StateID: Date] {
        let now = clock.now(), agenda = agenda
        var states: [StateID: Date] = [:]
        let hasLastMinute = settings.keepsLastMinuteLit && !agenda.isNextJoined(now: now, joined: Set(joined.keys), calls: calls)
        switch agenda.approach(now: now, warnMinutes: settings.warnMinutes, hasLastMinute: hasLastMinute) {
        case .soon(let since): states[.soon] = since
        case .lastMinute(let since): states[.last] = since
        case nil: break
        }
        states[.begun] = beginning?.meeting.start
        states[.also] = another?.start
        return states
    }

    // MARK: - Who is where

    private func join(_ meetings: [Meeting]) {
        let now = clock.now()
        joined = joined.filter { now.timeIntervalSince($0.value) < Agenda.newsTime }
        for meeting in meetings { joined[meeting.id] = meeting.start }
        onChange()
    }

    /// A call or a recording has begun or ended. While a call is on it speaks for itself, only a long one is remembered.
    func callsChanged() {
        let now = clock.now(), call = call()
        let ended = lastCall.flatMap { $0 != call && now.timeIntervalSince($0.since) >= Self.shortestCall ? $0 : nil }
        lastCall = call
        join(agenda.joined(by: [recording(), ended].compactMap { $0 }, now: now))
    }

    func linkOpened(_ address: String) { join(agenda.joinable(at: address, now: clock.now())) }

    func alreadyHere(_ id: String) { join(agenda.meetings.filter { $0.id == id }) }

    func news(of state: StateID) -> CalendarNews? {
        let beginning = state == .begun ? beginning : nil
        let meeting: Meeting? = switch state {
        case .soon, .last: agenda.next(after: clock.now())
        case .begun: beginning?.meeting
        case .also: another
        default: nil
        }
        return meeting.flatMap { meeting in
            Agenda([meeting]).events(on: meeting.start, calendar: clock.calendar()).first.map { CalendarNews(event: $0, isCalm: beginning?.isCalm ?? false) }
        }
    }

    /// "Another one started" has been on the notch for long enough.
    func forgetAnother() {
        toldAbout = clock.now()
        onChange()
    }

    /// The meeting a call or a recording that begins at this moment belongs to, also one that is about to begin.
    /// Its `id` is the one of the events in the panel.
    func meeting(at date: Date) -> Meeting? { agenda.meeting(at: date) }

    func hasMeeting(of call: OngoingCall, at date: Date) -> Bool { agenda.hasMeeting(of: call, at: date) }

    // MARK: - CalendarProviding

    func events(dayOffset: Int) -> [DayEvent] {
        let calendar = clock.calendar(), today = calendar.startOfDay(for: clock.now())
        guard access == .granted, let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { return [] }
        return all.events(on: day, calendar: calendar)
    }

    func requestAccess() {
        store.requestAccess { [weak self] in
            self?.reload()
            self?.onStoreChange()
        }
    }

    func choices(for source: DayEvent.Source) -> [CalendarChoice] {
        calendars.filter(\.isWritable).map { CalendarChoice(id: $0.id, title: $0.label) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func title(of id: String) -> String { calendars.first { $0.id == id }?.title ?? "" }
}
