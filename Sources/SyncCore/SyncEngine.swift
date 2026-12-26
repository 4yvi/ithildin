import Foundation

public final class SyncEngine {
    private let store: EventStoring

    public init(store: EventStoring) {
        self.store = store
    }

    /// What the owner has said to a run that was held back.
    public struct Consent: Equatable, Sendable {
        /// The numbers that were on the screen.
        public var report: SyncReport
        /// The copies of the last run are gone, and they are to be made once more.
        public var repeats: Bool

        public init(_ report: SyncReport = SyncReport(), repeats: Bool = false) {
            self.report = report
            self.repeats = repeats
        }
    }

    /// Runs one sync pass. Safe to call repeatedly: a second run without changes does nothing, and one that was cut short
    /// is finished by the next.
    /// - Parameters:
    ///   - journal: the copies known to be ours. Also after an error it holds what has been written until then. Without it
    ///     nothing is deleted. A dry run leaves it alone.
    ///   - consent: what the owner has agreed to, when it is more than usual.
    ///   - beforeWrite: called before every single write. An error from it ends the run right there.
    ///   - progress: writes done and planned.
    public func run(personalID: String, corpID: String, settings: SyncSettings, journal: inout Journal,
                    now: Date = Date(), dryRun: Bool = false, consent: Consent = Consent(),
                    beforeWrite: () throws -> Void = {},
                    progress: (Int, Int) -> Void = { _, _ in }) throws -> PassReport {
        let plans = try plans(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now)
        var report = PassReport()
        report.dryRun = dryRun
        for plan in plans { report[plan.direction] = Self.report(plan) }
        if dryRun { return report }
        // Plan both directions first, so the limits apply to the whole run.
        try check(plans, report.total, settings: settings, consent: consent)
        journal.forget(before: now.addingTimeInterval(-90 * 86400))
        for plan in plans { note(plan.found, of: plan, in: &journal) }
        if report.changes == 0 { return report }

        var done = 0
        let total = report.changes
        progress(0, total)
        for plan in plans {
            var refused = DirectionReport()
            func write(_ count: WritableKeyPath<DirectionReport, Int>, _ action: () throws -> Void) throws {
                try beforeWrite()
                do { try action() } catch is NotOurs { refused[keyPath: count] += 1 }
                done += 1
                progress(done, total)
            }
            for item in plan.creates {
                try write(\.created) {
                    let id = try store.create(item.draft, in: plan.targetCalendarID)
                    let copy = MirrorReference(
                        direction: plan.direction, hash: item.hash, calendarID: plan.targetCalendarID, start: item.draft.start
                    )
                    journal.note(copy, id: id, isAllDay: item.draft.isAllDay, wasSeen: false)
                }
            }
            for (mirror, draft) in plan.updates {
                try write(\.updated) { try store.update(id: mirror.event.id, with: draft, expecting: plan.reference(mirror)) }
            }
            for mirror in plan.deletes {
                try write(\.deleted) { try delete(mirror, of: plan, &journal) }
            }
            report[plan.direction].take(back: refused)
        }
        return report
    }

    private func delete(_ mirror: MirrorCopy, of plan: Plan, _ journal: inout Journal) throws {
        try store.delete(id: mirror.event.id, expecting: plan.reference(mirror))
        // Its twin that stays is still known.
        if !plan.found.contains(where: { $0.hash == mirror.hash }) { journal.forget(plan.direction, mirror.hash) }
    }

    private func note(_ mirrors: [MirrorCopy], of plan: Plan, in journal: inout Journal) {
        for mirror in mirrors {
            journal.note(plan.reference(mirror), id: mirror.event.id, isAllDay: mirror.event.isAllDay, wasSeen: true)
        }
    }

    private func check(_ plans: [Plan], _ total: SyncReport, settings: SyncSettings, consent: Consent) throws {
        let unmarked = plans.reduce(0) { $0 + $1.unmarked }, allowed = consent.report
        if unmarked > 0 { throw SyncError.marksLost(unmarked) }
        if plans.contains(where: { $0.gone > 0 }) && !consent.repeats { throw SyncError.tooMuch(total, because: .copiesGone) }
        if plans.contains(where: \.hasLostSources) && total.removed > allowed.removed {
            throw SyncError.tooMuch(total, because: .sourcesGone)
        }
        if total.removed > max(settings.maxDeletesPerRun, allowed.removed)
            || total.added + total.changed > max(settings.maxChangesPerRun, allowed.added + allowed.changed) {
            throw SyncError.tooMuch(total)
        }
    }

    private static func report(_ plan: Plan) -> DirectionReport {
        var part = DirectionReport()
        part.skipped = plan.skipped
        part.created = plan.creates.count
        part.updated = plan.updates.count
        part.deleted = plan.deletes.count
        part.strays = plan.strays.count
        return part
    }

    private func plans(personalID: String, corpID: String, settings: SyncSettings, journal: Journal, now: Date) throws -> [Plan] {
        guard !personalID.isEmpty, !corpID.isEmpty else { throw SyncError.notConfigured }
        guard personalID != corpID else { throw SyncError.sameCalendar }
        let (from, to) = window(now: now, settings: settings)
        let personal = try store.events(in: personalID, from: from, to: to)
        let corp = try store.events(in: corpID, from: from, to: to)
        func plan(_ direction: Direction, _ source: [CalendarEvent], _ target: [CalendarEvent], _ targetID: String) -> Plan {
            Planner(direction: direction, targetCalendarID: targetID, settings: settings, journal: journal, now: now)
                .plan(source: source, target: target)
        }
        return (settings.personalToCorp ? [plan(.personalToCorp, personal, corp, corpID)] : [])
            + (settings.corpToPersonal ? [plan(.corpToPersonal, corp, personal, personalID)] : [])
    }

    private func window(now: Date, settings: SyncSettings) -> (Date, Date) {
        let calendar = Calendar.current
        let from = calendar.date(byAdding: .day, value: -settings.daysBack, to: now) ?? now
        let to = calendar.date(byAdding: .day, value: settings.daysForward, to: now) ?? now
        return (from, to)
    }

    // MARK: - Removing by hand

    /// Removes the copies nobody can tell the origin of.
    /// - Parameter limit: the number the owner has agreed to. When there are more, nothing is removed.
    /// - Returns: how many are gone now.
    public func removeStrays(personalID: String, corpID: String, settings: SyncSettings, journal: inout Journal,
                             now: Date = Date(), limit: Int, beforeWrite: () throws -> Void = {}) throws -> Int {
        let found = try plans(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now)
            .flatMap { plan in plan.strays.map { ($0, plan.reference($0)) } }
        return try remove(found, &journal, limit: limit, forgets: false, beforeWrite: beforeWrite)
    }

    /// How many events `removeAllMirrors` would remove.
    public func countMirrors(personalID: String, corpID: String, settings: SyncSettings, journal: Journal, now: Date = Date()) throws -> Int {
        try mirrors(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now).count
    }

    /// Removes the mirrored events in both calendars (within the window), but not what somebody has made of them.
    @discardableResult
    public func removeAllMirrors(personalID: String, corpID: String, settings: SyncSettings, journal: inout Journal,
                                 now: Date = Date(), limit: Int = .max,
                                 beforeWrite: () throws -> Void = {}) throws -> Int {
        let found = try mirrors(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now)
        return try remove(found, &journal, limit: limit, forgets: true, beforeWrite: beforeWrite)
    }

    private func remove(
        _ found: [(MirrorCopy, MirrorReference)], _ journal: inout Journal, limit: Int, forgets: Bool, beforeWrite: () throws -> Void
    ) throws -> Int {
        if found.count > limit { throw SyncError.tooMuch(SyncReport(removed: found.count)) }
        var count = 0
        for (mirror, reference) in found {
            try beforeWrite()
            do {
                try store.delete(id: mirror.event.id, expecting: reference)
                count += 1
                if forgets { journal.forget(reference.direction, reference.hash) }
            } catch is NotOurs {}
        }
        return count
    }

    private func mirrors(personalID: String, corpID: String, settings: SyncSettings, journal: Journal, now: Date) throws
        -> [(MirrorCopy, MirrorReference)] {
        let (from, to) = window(now: now, settings: settings)
        return try [(personalID, Direction.corpToPersonal), (corpID, .personalToCorp)].filter { !$0.0.isEmpty }.flatMap { calendar, direction in
            try store.events(in: calendar, from: from, to: to).compactMap { event in
                guard MirrorCheck.isPlain(event), let mark = Marker.parse(event.notes), mark.direction == direction else { return nil }
                // Somebody has moved a copy of the copy to another time.
                if let entry = journal.entry(direction, mark.hash, in: calendar), !entry.isAtStart(of: event) { return nil }
                return (
                    MirrorCopy(event: event, hash: mark.hash),
                    MirrorReference(direction: direction, hash: mark.hash, calendarID: calendar, start: event.start)
                )
            }
        }
    }
}
