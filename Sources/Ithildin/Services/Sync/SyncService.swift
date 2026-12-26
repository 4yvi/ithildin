import CalendarCore
import Foundation
import IthildinKit
import NotchCore
import SyncCore

/// Keeps two calendars in step, the way CalMirror did. Until the owner has taken it over, and while CalMirror runs, nothing
/// is written: two programs at the same calendars would make everything twice.
@MainActor
final class SyncService: SyncProviding {
    struct Delays {
        /// Nothing is written sooner after the start.
        var first = 20.0
        /// After a change of the calendars or of the settings.
        var settle = 3.0
        /// Our own writes come back as changes of the calendars.
        var echo = 15.0
        var between = 300.0
        /// A pass that takes longer is shown.
        var patience = 1.0
    }

    /// Asked from the thread that writes.
    private final class Permit: Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var isTakenBack = false
        private let isBusy: @Sendable () -> Bool

        init(isBusy: @escaping @Sendable () -> Bool) { self.isBusy = isBusy }

        func takeBack() { lock.withLock { isTakenBack = true } }

        func check() throws {
            if lock.withLock({ isTakenBack }) || isBusy() { throw CancellationError() }
        }
    }

    private enum Job { case pass, removal }

    var onChange: () -> Void = {}
    private(set) var lastReport: SyncReport?
    private(set) var dryRunReport: SyncReport?
    private(set) var mirroredCount: Int?
    /// How many copies the last removal has removed. Nil while it runs, and when it has failed.
    private(set) var removedCount: Int?
    /// Why the last pass, dry run or removal has failed.
    private(set) var problem: String?

    var settings: Settings {
        didSet { settingsChanged(from: oldValue) }
    }

    private let calendar: CalendarService, programs: OtherPrograms, memory: ServiceMemory, clock: WallClock, delays: Delays
    /// False with a home of its own: then there are only dry runs.
    private let mayWrite: Bool
    private let journal: JournalFile
    /// CalMirror has been on this Mac when the app was started.
    private let hadCalMirror: Bool
    private var startedAt: Date?
    private var job: (kind: Job, permit: Permit)?
    private var progress: (done: Int, total: Int)?
    private var isSlow = false
    private var blocked: (report: SyncReport, reason: HoldReason)?
    private var finishedAt = Date.distantPast
    private var syncedAt: Date?
    private var timer: Timer?
    /// What the next pass may do because the owner has pressed a button.
    private var isForced = false
    private var consent = SyncEngine.Consent()
    private var patience: Timer?
    /// Another dry run or count makes the answer of the last one worthless.
    private var question = 0

    init(
        calendar: CalendarService, programs: OtherPrograms, memory: ServiceMemory, journal: JournalFile, settings: Settings, mayWrite: Bool,
        clock: WallClock = .live, delays: Delays = Delays()
    ) {
        self.calendar = calendar
        self.programs = programs
        self.memory = memory
        self.journal = journal
        self.settings = settings
        self.mayWrite = mayWrite
        self.clock = clock
        self.delays = delays
        hadCalMirror = programs.isInstalled(.calMirror) || memory.has(.calMirrorWasRead) && !settings.personalCalendarID.isEmpty
    }

    func start() {
        startedAt = Date()
        schedule(after: delays.first)
    }

    func stop() {
        startedAt = nil
        job?.permit.takeBack()
        for timer in [timer, patience] { timer?.invalidate() }
    }

    // MARK: - What is allowed

    private var isOurs: Bool { memory.has(.syncIsOurs) }
    private var isConfigured: Bool {
        !settings.personalCalendarID.isEmpty && !settings.workCalendarID.isEmpty && settings.personalCalendarID != settings.workCalendarID
    }
    private var canRead: Bool { calendar.access == .granted && isConfigured }
    private var isOn: Bool { settings.enabledParts.contains(.mirror) }
    /// A part that is off writes nothing, not even with a click. A pause is only for what goes on by itself.
    private var canWrite: Bool { startedAt != nil && isOn && mayWrite && isOurs && canRead && !programs.isRunning(.calMirror) }

    var state: SyncState {
        if let progress { return .running(done: progress.done, total: progress.total) }
        if job?.kind == .pass && isSlow { return .running(done: 0, total: 0) }
        if calendar.access != .granted { return .noAccess }
        if !isConfigured { return .notConfigured }
        if programs.isRunning(.calMirror) { return .standby(reason: OtherPrograms.Program.calMirror.name) }
        if !isOurs || !mayWrite { return .standby(reason: "") }
        if settings.isSyncPaused { return .paused }
        if let blocked { return .blocked(blocked.report, because: blocked.reason) }
        if let problem { return .failed(problem) }
        return .idle
    }

    var syncTakeover: Takeover? {
        let isRunning = programs.isRunning(.calMirror)
        if isOurs && !isRunning { return nil }
        var takeover = Takeover(app: OtherPrograms.Program.calMirror.name, isRunning: isRunning)
        takeover.isReplacement = isRunning || hadCalMirror
        return takeover
    }

    var personalName: String { calendar.title(of: settings.personalCalendarID) }
    var workName: String { calendar.title(of: settings.workCalendarID) }

    // MARK: - When

    /// CalMirror has been started or has quit.
    func programsChanged() {
        if programs.isRunning(.calMirror) { job?.permit.takeBack() } else { schedule(after: delays.settle) }
        onChange()
    }

    func calendarsChanged() {
        if job != nil || timer != nil && Date().timeIntervalSince(finishedAt) < delays.echo { return }
        schedule(after: delays.settle)
    }

    /// What a plan depends on.
    private static func rules(_ settings: Settings) -> [String] {
        let flags = [settings.mirrorsPersonalToWork, settings.mirrorsWorkToPersonal, settings.skipsAllDay, settings.skipsFree]
        return [settings.personalCalendarID, settings.workCalendarID, settings.blockName, settings.excludedWords] + flags.map(String.init)
    }

    /// Other rules make another pass. The one that runs by the old ones stops where it is, the next one finishes it.
    private func settingsChanged(from old: Settings) {
        let isSwitched = settings.isSyncPaused != old.isSyncPaused || settings.enabledParts.contains(.mirror) != old.enabledParts.contains(.mirror)
        if Self.rules(settings) != Self.rules(old) {
            question += 1
            (dryRunReport, mirroredCount, blocked, problem) = (nil, nil, nil, nil)
        } else if !isSwitched {
            return
        }
        (isForced, consent) = (false, SyncEngine.Consent())
        if job?.kind == .pass || !isOn { job?.permit.takeBack() }
        schedule(after: delays.settle)
    }

    private func schedule(after seconds: Double) {
        guard let startedAt else { return }
        timer?.invalidate()
        let date = max(Date().addingTimeInterval(seconds), startedAt.addingTimeInterval(delays.first))
        timer = .once(at: date, tolerance: seconds > 60 ? 10 : 0) { [weak self] in
            self?.timer = nil
            self?.pass()
        }
    }

    // MARK: - Passes

    private var rules: SyncSettings {
        var rules = SyncSettings()
        (rules.personalToCorp, rules.corpToPersonal) = (settings.mirrorsPersonalToWork, settings.mirrorsWorkToPersonal)
        (rules.skipAllDay, rules.skipFree) = (settings.skipsAllDay, settings.skipsFree)
        rules.blockTitle = settings.blockName
        rules.excludeKeywords = settings.excludedWords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return rules
    }

    private func begin(_ kind: Job) -> Permit {
        let programs = programs, permit = Permit { programs.isRunning(.calMirror) }
        job = (kind, permit)
        (problem, blocked) = (nil, nil)
        return permit
    }

    private func pass() {
        let isForced = isForced, consent = consent
        (self.isForced, self.consent) = (false, SyncEngine.Consent())
        // It comes back by itself: with a change of the settings, of the access or of the programs.
        guard canWrite, !settings.isSyncPaused || isForced else { return }
        // The one that runs makes the next appointment.
        if job != nil { return }
        let wasBlocked = blocked, permit = begin(.pass)
        // The question stays until there is another answer.
        blocked = wasBlocked
        isSlow = false
        patience = .once(at: Date().addingTimeInterval(delays.patience)) { [weak self] in
            self?.isSlow = true
            self?.onChange()
        }
        let store = calendar.store, rules = rules, personal = settings.personalCalendarID, work = settings.workCalendarID, now = clock.now()
        let file = journal
        let report: @Sendable (Int, Int) -> Void = { done, total in
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.moved(done, total, permit) } }
        }
        store.queue.async {
            let result = Result<PassReport, any Error> {
                try permit.check()
                let old = file.load()
                var journal = old
                // What was written before an error is ours too.
                defer { if journal != old { file.save(journal) } }
                return try SyncEngine(store: store).run(
                    personalID: personal, corpID: work, settings: rules, journal: &journal, now: now, consent: consent,
                    beforeWrite: permit.check, progress: report
                )
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.passed(result) } }
        }
    }

    private func moved(_ done: Int, _ total: Int, _ permit: Permit) {
        if job?.permit !== permit { return }
        progress = (done, total)
        onChange()
    }

    private func passed(_ result: Result<PassReport, any Error>) {
        end()
        // Whatever was to be seen before a pass is not true after it.
        (dryRunReport, mirroredCount) = (nil, nil)
        var pause = delays.between
        switch result {
        case .success(let report):
            blocked = nil
            lastReport = report.total
            if report.changes > 0 { syncedAt = clock.now() }
        case .failure(SyncError.tooMuch(let plan, let reason)): blocked = (plan, reason)
        case .failure(is CancellationError):
            blocked = nil
            pause = delays.settle
        case .failure(let error):
            blocked = nil
            problem = explain(error)
        }
        schedule(after: pause)
        onChange()
    }

    private func explain(_ error: any Error) -> String {
        if case SyncError.marksLost(let count) = error { return Formatters(settings.language).marksLost(count) }
        return error.localizedDescription
    }

    private func end() {
        patience?.invalidate()
        (job, progress, isSlow) = (nil, nil, false)
        finishedAt = Date()
    }

    // MARK: - What the owner does

    func syncNow(dryRun: Bool) {
        if !dryRun {
            isForced = true
            return schedule(after: 0)
        }
        ask({ engine, personal, work, rules, journal, now in
            var journal = journal
            return try engine.run(personalID: personal, corpID: work, settings: rules, journal: &journal, now: now, dryRun: true).total
        }, then: { $0.dryRunReport = $1 })
    }

    func countMirrored() {
        ask({ try $0.countMirrors(personalID: $1, corpID: $2, settings: $3, journal: $4, now: $5) }, then: { $0.mirroredCount = $1 })
    }

    /// Only reads, so it may be done at any time.
    private func ask<Answer: Sendable>(
        _ read: @escaping @Sendable (SyncEngine, String, String, SyncSettings, Journal, Date) throws -> Answer,
        then keep: @escaping @MainActor (SyncService, Answer) -> Void
    ) {
        question += 1
        (dryRunReport, mirroredCount, problem) = (nil, nil, nil)
        onChange()
        guard canRead else { return }
        let question = question, store = calendar.store, rules = rules, now = clock.now()
        let personal = settings.personalCalendarID, work = settings.workCalendarID, file = journal
        store.queue.async {
            let result = Result<Answer, any Error> { try read(SyncEngine(store: store), personal, work, rules, file.load(), now) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self, question == self.question else { return }
                    switch result {
                    case .success(let answer): keep(self, answer)
                    case .failure(let error): self.problem = error.localizedDescription
                    }
                    self.onChange()
                }
            }
        }
    }

    /// The owner has seen what the pass would do. If it has grown since, it asks again.
    func allowBlocked() {
        guard let blocked else { return }
        (isForced, consent) = (true, SyncEngine.Consent(blocked.report, repeats: blocked.reason == .copiesGone))
        schedule(after: 0)
    }

    func takeOverSync() {
        guard mayWrite, isOn, canRead, !isOurs, !programs.isRunning(.calMirror), let seen = dryRunReport else { return }
        memory.set(.syncIsOurs)
        consent = SyncEngine.Consent(seen)
        schedule(after: 0)
        onChange()
    }

    /// Only as many as the owner has seen and agreed to.
    func removeAllMirrors() -> Bool {
        guard let count = mirroredCount else { return false }
        return remove { try $0.removeAllMirrors(personalID: $1, corpID: $2, settings: $3, journal: &$4, now: $5, limit: count, beforeWrite: $6) }
    }

    /// The copies without an origin, as many as the last answer has told about.
    func removeStrays() -> Bool {
        guard let count = (dryRunReport ?? lastReport)?.strays, count > 0 else { return false }
        return remove { try $0.removeStrays(personalID: $1, corpID: $2, settings: $3, journal: &$4, now: $5, limit: count, beforeWrite: $6) }
    }

    private func remove(
        _ action: @escaping @Sendable (SyncEngine, String, String, SyncSettings, inout Journal, Date, () throws -> Void) throws -> Int
    ) -> Bool {
        guard canWrite, job == nil else { return false }
        removedCount = nil
        let permit = begin(.removal), store = calendar.store, rules = rules, now = clock.now(), file = journal
        let personal = settings.personalCalendarID, work = settings.workCalendarID
        store.queue.async {
            let result = Result<Int, any Error> {
                try permit.check()
                var journal = file.load()
                defer { file.save(journal) }
                return try action(SyncEngine(store: store), personal, work, rules, &journal, now, permit.check)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.removed(result) } }
        }
        return true
    }

    private func removed(_ result: Result<Int, any Error>) {
        end()
        (dryRunReport, mirroredCount) = (nil, nil)
        switch result {
        case .success(let count):
            removedCount = count
            lastReport?.strays = 0
        // There are more than the owner has seen. A new look has to come first.
        case .failure(SyncError.tooMuch): problem = Phrase.copiesChanged(settings.language)
        case .failure(is CancellationError): problem = Phrase.removalStopped(settings.language)
        case .failure(let error): problem = explain(error)
        }
        // A pass whose time came during the removal has not taken place.
        schedule(after: delays.between)
        onChange()
    }

    // MARK: - The notch

    var states: [StateID: Date] {
        var states: [StateID: Date] = [:]
        if progress != nil || job?.kind == .pass && isSlow { states[.sync] = finishedAt } else if let syncedAt { states[.synced] = syncedAt }
        return states
    }

    func forgetSynced() {
        syncedAt = nil
        onChange()
    }
}
