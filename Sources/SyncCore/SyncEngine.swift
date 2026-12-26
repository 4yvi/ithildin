import Foundation

public final class SyncEngine {
    private let store: EventStoring

    public init(store: EventStoring) {
        self.store = store
    }

    /// What the owner has said to a plan that was on the screen.
    public struct Consent: Equatable, Sendable {
        /// `PassReport.plan`. Whatever has changed since then is not agreed to.
        public var plan: String?
        /// Nothing at all may be done but this. So it is with the first pass.
        public var isOnlyThis: Bool

        public init(_ plan: String? = nil, isOnlyThis: Bool = false) {
            self.plan = plan
            self.isOnlyThis = isOnlyThis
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
    /// - Throws: `Held` when the owner has to be asked.
    public func run(personalID: String, corpID: String, settings: SyncSettings, journal: inout Journal,
                    now: Date = Date(), dryRun: Bool = false, consent: Consent = Consent(),
                    beforeWrite: () throws -> Void = {},
                    progress: (Int, Int) -> Void = { _, _ in }) throws -> PassReport {
        let plans = try plans(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now)
        var report = Self.report(plans)
        report.dryRun = dryRun
        if dryRun { return report }
        // Plan both directions first, so the limits apply to the whole run.
        if let reason = Self.question(plans, report, settings: settings, consent: consent) { throw Held(report: report, reason: reason) }
        journal.forget(before: now.addingTimeInterval(-90 * 86400))
        for plan in plans {
            for item in plan.found { journal.write(Self.note(item, of: plan)) }
            for hash in plan.unmarked { journal.letGo(plan.direction, hash) }
        }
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
            for item in plan.creates { try write(\.created) { try create(item, of: plan, &journal) } }
            for item in plan.updates { try write(\.updated) { try update(item, of: plan, &journal) } }
            for mirror in plan.deletes { try write(\.deleted) { try delete(mirror, of: plan, &journal) } }
            report[plan.direction].take(back: refused)
        }
        return report
    }

    private func create(_ item: Plan.Create, of plan: Plan, _ journal: inout Journal) throws {
        let id = try store.create(item.draft, in: plan.targetCalendarID), content = Fingerprint(item.draft)
        let reference = MirrorReference(
            direction: plan.direction, hash: item.hash, calendarID: plan.targetCalendarID, start: item.draft.start, content: content
        )
        journal.write(Journal.Note(
            reference: reference, id: id, isAllDay: item.draft.isAllDay, wasSeen: false, written: content, kept: content, source: item.source
        ))
    }

    private func update(_ item: Plan.Found, of plan: Plan, _ journal: inout Journal) throws {
        try store.update(id: item.mirror.event.id, with: item.draft, expecting: plan.reference(item.mirror))
        var note = Self.note(item, of: plan)
        (note.written, note.kept, note.isAllDay) = (Fingerprint(item.draft), Fingerprint(item.draft), item.draft.isAllDay)
        journal.write(note)
    }

    private func delete(_ mirror: MirrorCopy, of plan: Plan, _ journal: inout Journal) throws {
        try store.delete(id: mirror.event.id, expecting: plan.reference(mirror))
        // Its twin that stays is still known, and so is what somebody has made of another one.
        let others = plan.found.map(\.mirror) + plan.left.map(\.mirror)
        if !others.contains(where: { $0.hash == mirror.hash }) { journal.forget(plan.direction, mirror.hash) }
    }

    /// What has just been read is what the server has made of our copy.
    private static func note(_ item: Plan.Found, of plan: Plan) -> Journal.Note {
        Journal.Note(
            reference: plan.reference(item.mirror), id: item.mirror.event.id, isAllDay: item.mirror.event.isAllDay, wasSeen: true,
            written: item.written, kept: Fingerprint(item.mirror.event), source: item.source
        )
    }

    /// What the owner has to be asked. Nil when the run may go on.
    private static func question(_ plans: [Plan], _ report: PassReport, settings: SyncSettings, consent: Consent) -> HoldReason? {
        if consent.plan == report.plan { return nil }
        let unmarked = plans.reduce(0) { $0 + $1.unmarked.count }, total = report.total
        if unmarked > 0 { return .marksLost(unmarked) }
        if plans.contains(where: { $0.gone > 0 }) { return .copiesGone }
        if plans.contains(where: \.hasLostSources) { return .sourcesGone }
        if total.removed > settings.maxDeletesPerRun || total.added + total.changed > settings.maxChangesPerRun { return .large }
        return consent.isOnlyThis && !total.isEmpty ? .notShown : nil
    }

    private static func report(_ plans: [Plan]) -> PassReport {
        var report = PassReport()
        for plan in plans {
            var part = DirectionReport()
            part.skipped = plan.skipped
            part.created = plan.creates.count
            part.updated = plan.updates.count
            part.deleted = plan.deletes.count
            part.strays = plan.left.count
            report[plan.direction] = part
            report.left += plan.left.map { plan.copy($0.mirror, $0.reason) }
        }
        report.plan = fnv1a(plans.flatMap(\.lines).joined(separator: "\n"))
        return report
    }

    private func plans(personalID: String, corpID: String, settings: SyncSettings, journal: Journal, now: Date) throws -> [Plan] {
        guard !personalID.isEmpty, !corpID.isEmpty else { throw SyncError.notConfigured }
        guard personalID != corpID else { throw SyncError.sameCalendar }
        let (from, to) = window(now: now, settings: settings)
        let personal = try store.events(in: personalID, from: from, to: to)
        let corp = try store.events(in: corpID, from: from, to: to)
        func planner(_ direction: Direction, _ targetID: String) -> Planner {
            Planner(direction: direction, targetCalendarID: targetID, settings: settings, journal: journal, now: now)
        }
        // The full copies first: one that has lost its mark looks like an event of the owner.
        let copies = settings.corpToPersonal ? planner(.corpToPersonal, personalID).plan(source: corp, target: personal) : nil
        let blocks = settings.personalToCorp
            ? planner(.personalToCorp, corpID).plan(source: personal, target: corp, ignoring: copies?.unmarkedIDs ?? []) : nil
        return [blocks, copies].compactMap { $0 }
    }

    private func window(now: Date, settings: SyncSettings) -> (Date, Date) {
        let calendar = Calendar.current
        let from = calendar.date(byAdding: .day, value: -settings.daysBack, to: now) ?? now
        let to = calendar.date(byAdding: .day, value: settings.daysForward, to: now) ?? now
        return (from, to)
    }

    // MARK: - Removing by hand

    /// The copies that are proven to be ours and untouched, and how many marked events there are besides (within the window).
    public func mirrors(personalID: String, corpID: String, settings: SyncSettings, journal: Journal, now: Date = Date()) throws
        -> (ours: [SyncCopy], others: Int) {
        var settings = settings
        (settings.personalToCorp, settings.corpToPersonal) = (true, true)
        let plans = try plans(personalID: personalID, corpID: corpID, settings: settings, journal: journal, now: now)
        let ours = plans.flatMap { plan in (plan.found.map(\.mirror) + plan.deletes).map { plan.copy($0) } }
        let (from, to) = window(now: now, settings: settings)
        let marked = try [personalID, corpID].flatMap { try store.events(in: $0, from: from, to: to) }.filter(\.isMirror)
        return (ours.sorted { $0.start < $1.start }, marked.count - ours.count)
    }

    /// Removes exactly these, and of these only what has not been changed since it was shown.
    /// - Returns: the identifiers of those that are gone now.
    public func remove(_ copies: [SyncCopy], journal: inout Journal, beforeWrite: () throws -> Void = {}) throws -> [String] {
        var gone: [String] = []
        for copy in copies where copy.isRemovable {
            try beforeWrite()
            do { try store.delete(id: copy.id, expecting: copy.reference) } catch is NotOurs { continue }
            gone.append(copy.id)
            let known = copy.reference
            // Another copy of the same event is still known.
            if copy.reason == nil || journal.entry(known.direction, known.hash, in: known.calendarID)?.ids.last == copy.id {
                journal.forget(known.direction, known.hash)
            }
        }
        return gone
    }
}
