import Foundation

/// A copy that is in the calendar, with the mark it had when it was read.
struct MirrorCopy: Equatable {
    var event: CalendarEvent
    var hash: String
}

/// What one run would do in one direction.
struct Plan {
    struct Create: Equatable {
        var hash: String
        var draft: EventDraft
        var source: String
    }

    /// A copy next to its event.
    struct Found {
        var mirror: MirrorCopy
        var draft: EventDraft
        var source: String
        /// It shows what we have written the last time, not what the event is now.
        var isOld: Bool
        /// What we wanted to be in it.
        var written: Fingerprint
    }

    var direction: Direction
    var targetCalendarID: String
    var creates: [Create] = []
    var deletes: [MirrorCopy] = []
    var found: [Found] = []
    /// Copies the owner has changed, or that nothing proves to be ours.
    var left: [(mirror: MirrorCopy, reason: SyncCopy.Reason)] = []
    var skipped = 0
    /// Copies of the last run that are gone.
    var gone = 0
    /// Copies without their marks. Nothing is made in their place.
    var unmarked: [String] = []
    /// The same and those the owner has let go before, with what they are called now.
    var letGo: [(hash: String, ids: [String])] = []
    /// The events those are now. They are not to be copied back.
    var unmarkedKeys: Set<String> = []
    /// Copies deleted here and made there because a date of the same event has been moved.
    var moved = 0
    var hasLostSources = false

    var updates: [Found] { found.filter(\.isOld) }

    func reference(_ mirror: MirrorCopy) -> MirrorReference {
        MirrorReference(
            direction: direction, hash: mirror.hash, calendarID: targetCalendarID, start: mirror.event.start, content: Fingerprint(mirror.event)
        )
    }

    func copy(_ mirror: MirrorCopy, _ reason: SyncCopy.Reason? = nil) -> SyncCopy {
        SyncCopy(event: mirror.event, reason: reason, reference: reference(mirror))
    }

    /// Everything that would be written, down to the last letter.
    var lines: [String] {
        func line(_ draft: EventDraft) -> String { "\(draft)" }
        return creates.map { "create \($0.hash) \(line($0.draft))" }
            + updates.map { "update \($0.mirror.event) \(line($0.draft))" } + deletes.map { "delete \($0.event)" }
            + unmarked.map { "leave \($0)" } + [direction.rawValue, targetCalendarID]
    }
}

/// Compares two calendars in one direction. Knows nothing of writing.
struct Planner {
    let direction: Direction
    let targetCalendarID: String
    let settings: SyncSettings
    let journal: Journal
    let now: Date

    private typealias Wanted = (source: CalendarEvent, draft: EventDraft)

    /// - Parameter ignored: the keys of events of the source that once were copies.
    func plan(source: [CalendarEvent], target: [CalendarEvent], ignoring ignored: Set<String> = []) -> Plan {
        var plan = Plan(direction: direction, targetCalendarID: targetCalendarID)

        // What the target should contain, by source hash. Mirrors are never sources (no loops).
        var wanted: [String: Wanted] = [:]
        for event in source where !event.isMirror {
            guard isEligible(event), !ignored.contains(event.key) else {
                plan.skipped += 1
                continue
            }
            let hash = fnv1a(event.key)
            wanted[hash] = (event, makeDraft(event, hash: hash))
        }

        // What the target already contains, by marker.
        var existing: [String: [MirrorCopy]] = [:]
        for event in target {
            guard let marker = Marker.parse(event.notes), marker.direction == direction else { continue }
            existing[marker.hash, default: []].append(MirrorCopy(event: event, hash: marker.hash))
        }

        for hash in wanted.keys.sorted() {
            guard let item = wanted[hash] else { continue }
            let copies = existing[hash] ?? [], inPlace = copies.filter { Self.isSameStart($0.event, item.source) }
            plan.skipped += copies.count - inPlace.count
            if inPlace.isEmpty { create(item, hash, target, &plan) } else { keep(inPlace, item, target, &plan) }
        }
        for hash in existing.keys.sorted() where wanted[hash] == nil { judge(existing[hash] ?? [], hash, &plan) }
        countLosses(&plan, wanted: wanted)
        return plan
    }

    // MARK: - Copies

    /// The event is at the time its key was made of. A copy that has been moved is not our copy any more.
    private static func isSameStart(_ mirror: CalendarEvent, _ source: CalendarEvent) -> Bool {
        if mirror.isAllDay && source.isAllDay { return Journal.day(mirror.start) == Journal.day(source.start) }
        return abs(mirror.start.timeIntervalSince(source.start)) <= 1
    }

    /// Our copies that have lost their marks, or the same thing at the same time. All of them: there may be twins.
    private func unmarked(_ item: Wanted, _ entry: Journal.Entry, _ hash: String, _ target: [CalendarEvent]) -> [CalendarEvent] {
        let mark = Marker.make(direction, hash: hash), draft = item.draft
        return target.filter { event in
            !event.isMirror && Self.isSameStart(event, item.source) && (entry.isCopy(event, without: mark)
                || event.title == draft.title && abs(event.end.timeIntervalSince(draft.end)) <= 1)
        }
    }

    private func create(_ item: Wanted, _ hash: String, _ target: [CalendarEvent], _ plan: inout Plan) {
        let entry = journal.entry(direction, hash, in: targetCalendarID)
        let unmarked = entry.map { self.unmarked(item, $0, hash, target) } ?? []
        if !unmarked.isEmpty {
            plan.unmarkedKeys.formUnion(unmarked.map(\.key))
            plan.letGo.append((hash, unmarked.map(\.id)))
            if entry?.isLetGo == true { plan.skipped += 1 } else { plan.unmarked.append(hash) }
            return
        }
        plan.creates.append(Plan.Create(hash: hash, draft: item.draft, source: fnv1a(item.source.id)))
        // A copy that was read back is deleted by its owner every now and then, and just comes back. So does one let go.
        if let entry, !entry.wasSeen, entry.isLetGo != true, !target.contains(where: { $0.id == entry.ids.last }) { plan.gone += 1 }
    }

    /// Nobody has changed anything in it since we wrote it or found it right.
    private func isUntouched(_ copy: MirrorCopy, _ entry: Journal.Entry?) -> Bool {
        MirrorCheck.isPlain(copy.event) && entry?.kept?.isKept(in: copy.event) == true
    }

    /// One of the untouched copies at the right time is the mirror: the one we know, or one that is right already, or the first.
    /// When there is none the event has a copy all the same, only that it is the owner's now.
    private func keep(_ copies: [MirrorCopy], _ item: Wanted, _ target: [CalendarEvent], _ plan: inout Plan) {
        let entry = journal.entry(direction, copies[0].hash, in: targetCalendarID), wanted = Fingerprint(item.draft)
        func isRight(_ copy: MirrorCopy) -> Bool { MirrorCheck.isPlain(copy.event) && wanted.isKept(in: copy.event) }
        let ours = copies.filter { isRight($0) || isUntouched($0, entry) }
        plan.left += copies.filter { !ours.contains($0) }.map { ($0, .changed) }
        if let entry, entry.isLetGo == true {
            // Only what we know: ours is not deleted for an event that merely has the same title.
            let mark = Marker.make(direction, hash: copies[0].hash)
            let unmarked = target.filter { !$0.isMirror && entry.isCopy($0, without: mark) }
            if !unmarked.isEmpty {
                // It could not be read for a while, and another one was made. The one that was let go is enough.
                plan.letGo.append((copies[0].hash, unmarked.map(\.id)))
                plan.unmarkedKeys.formUnion(unmarked.map(\.key))
                return plan.deletes += ours
            }
        }
        guard let kept = ours.firstIndex(where: { $0.event.id == entry?.ids.last }) ?? ours.firstIndex(where: isRight) ?? ours.indices.first else {
            return
        }
        // The server may have made something else of what we have written. That is no reason to write it again.
        let isWritten = entry?.written?.isSame(as: item.draft) == true && isUntouched(ours[kept], entry), isOld = !isWritten && !isRight(ours[kept])
        plan.found.append(Plan.Found(
            mirror: ours[kept], draft: item.draft, source: fnv1a(item.source.id), isOld: isOld, written: isOld ? entry?.written ?? wanted : wanted
        ))
        let twins = ours.indices.filter { $0 != kept }.map { ours[$0] }
        if entry == nil { plan.left += twins.map { ($0, .noOriginal) } } else { plan.deletes += twins }
    }

    /// The event these are copies of is gone.
    private func judge(_ copies: [MirrorCopy], _ hash: String, _ plan: inout Plan) {
        let entry = journal.entry(direction, hash, in: targetCalendarID)
        for copy in copies {
            if let entry, !entry.isAtStart(of: copy.event) {
                plan.skipped += 1
            } else if isUntouched(copy, entry) {
                plan.deletes.append(copy)
            } else {
                plan.left.append((copy, entry?.kept == nil ? .noOriginal : .changed))
            }
        }
    }

    /// Nobody deletes most of a calendar in a moment, but an account that is being set up again looks like that. What is
    /// over does not count: some servers keep only what is ahead, and every weekend would bring a question. Nor does a date
    /// that has only been moved.
    private func countLosses(_ plan: inout Plan, wanted: [String: Wanted]) {
        var moved = Dictionary(plan.creates.map { ($0.source, 1) }, uniquingKeysWith: +), lost = 0
        let orphans = plan.deletes.filter { wanted[$0.hash] == nil }, ahead = orphans.filter { $0.event.end > now }
        for (index, mirror) in (ahead + orphans.filter { $0.event.end <= now }).enumerated() {
            let source = journal.entry(direction, mirror.hash, in: targetCalendarID)?.source ?? ""
            if let count = moved[source], count > 0 {
                moved[source] = count - 1
                plan.moved += 1
            } else if index < ahead.count {
                lost += 1
            }
        }
        let rest = plan.found.filter { $0.mirror.event.end > now }.count
        plan.hasLostSources = lost > settings.usualLosses && lost > rest
    }

    // MARK: - Drafts

    func isEligible(_ event: CalendarEvent) -> Bool {
        if event.isDeclined || event.isCancelled { return false }
        if settings.skipAllDay && event.isAllDay { return false }
        if settings.skipFree && !event.isBusy { return false }
        switch direction {
        case .personalToCorp:
            let title = event.title.lowercased()
            for keyword in settings.excludeKeywords where !keyword.isEmpty && title.contains(keyword.lowercased()) {
                return false
            }
        case .corpToPersonal:
            // Safety net if the server stripped our marker from a block we created.
            let notes = (event.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if event.title == settings.blockTitle && notes.isEmpty { return false }
        }
        return true
    }

    func makeDraft(_ event: CalendarEvent, hash: String) -> EventDraft {
        let marker = Marker.make(direction, hash: hash)
        switch direction {
        case .personalToCorp:
            // Nothing but time and the block title leaves the personal calendar.
            return EventDraft(title: settings.blockTitle, start: event.start, end: event.end,
                              isAllDay: event.isAllDay, location: nil, notes: marker, url: nil, isBusy: true)
        case .corpToPersonal:
            let body = (event.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = body.isEmpty ? marker : body + "\n\n" + marker
            return EventDraft(title: event.title, start: event.start, end: event.end,
                              isAllDay: event.isAllDay, location: event.location, notes: notes,
                              url: event.url, isBusy: event.isBusy)
        }
    }
}
