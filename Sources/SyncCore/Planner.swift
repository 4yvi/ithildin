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
    }

    var direction: Direction
    var targetCalendarID: String
    var creates: [Create] = []
    var updates: [(mirror: MirrorCopy, draft: EventDraft)] = []
    var deletes: [MirrorCopy] = []
    /// Copies that may be ours, but nothing proves it.
    var strays: [MirrorCopy] = []
    /// Copies next to their events, up to date or to be updated.
    var found: [MirrorCopy] = []
    var skipped = 0
    /// Copies of the last run that are gone, and how many of them are still there without their marks.
    var gone = 0, unmarked = 0
    var hasLostSources = false

    func reference(_ mirror: MirrorCopy) -> MirrorReference {
        MirrorReference(direction: direction, hash: mirror.hash, calendarID: targetCalendarID, start: mirror.event.start)
    }
}

/// Compares two calendars in one direction. Knows nothing of writing.
struct Planner {
    let direction: Direction
    let targetCalendarID: String
    let settings: SyncSettings
    let journal: Journal
    let now: Date

    func plan(source: [CalendarEvent], target: [CalendarEvent]) -> Plan {
        var plan = Plan(direction: direction, targetCalendarID: targetCalendarID)

        // What the target should contain, by source hash. Mirrors are never sources (no loops).
        var wanted: [String: (source: CalendarEvent, draft: EventDraft)] = [:]
        for event in source where !event.isMirror {
            guard isEligible(event) else {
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
            if MirrorCheck.isPlain(event) {
                existing[marker.hash, default: []].append(MirrorCopy(event: event, hash: marker.hash))
            } else {
                plan.skipped += 1
            }
        }

        for hash in wanted.keys.sorted() {
            guard let (source, draft) = wanted[hash] else { continue }
            let copies = existing[hash] ?? [], real = copies.filter { Self.isSameStart($0.event, source) }
            plan.skipped += copies.count - real.count
            if real.isEmpty { create(draft, hash, target, &plan) } else { keep(real, draft, &plan) }
        }
        var orphans: [MirrorCopy] = []
        for hash in existing.keys.sorted() where wanted[hash] == nil { orphans += judge(existing[hash] ?? [], hash, &plan) }
        plan.deletes += orphans
        plan.hasLostSources = hasLostSources(orphans, plan, isEmpty: !source.contains { !$0.isMirror })
        return plan
    }

    // MARK: - Copies

    /// The event is at the time its key was made of. A copy that has been moved is not our copy any more.
    private static func isSameStart(_ mirror: CalendarEvent, _ source: CalendarEvent) -> Bool {
        if mirror.isAllDay && source.isAllDay { return Journal.day(mirror.start) == Journal.day(source.start) }
        return abs(mirror.start.timeIntervalSince(source.start)) <= 1
    }

    private func create(_ draft: EventDraft, _ hash: String, _ target: [CalendarEvent], _ plan: inout Plan) {
        plan.creates.append(Plan.Create(hash: hash, draft: draft))
        guard let entry = journal.entry(direction, hash, in: targetCalendarID) else { return }
        // It is at the same time under the same title, only without its mark, or the server has added people to it.
        let isThere = target.contains { event in
            let mark = Marker.parse(event.notes)
            return (mark == nil || mark?.hash == hash) && event.title == draft.title
                && abs(event.start.timeIntervalSince(draft.start)) <= 1 && abs(event.end.timeIntervalSince(draft.end)) <= 1
        }
        // A copy that was read back is deleted by its owner every now and then, and just comes back.
        if entry.wasSeen && !isThere { return }
        plan.gone += 1
        // The mark may live until the server has had its turn, so a copy that has been read back is no proof that marks
        // are kept. The first time it may be the owner who has emptied the notes, the second time it is not.
        if isThere && (!entry.wasSeen || entry.ids.count > 1) { plan.unmarked += 1 }
    }

    /// One of the copies at the right time is the mirror: the one we know, or one that is right already, or the only one.
    private func keep(_ copies: [MirrorCopy], _ draft: EventDraft, _ plan: inout Plan) {
        let entry = journal.entry(direction, copies[0].hash, in: targetCalendarID)
        let known = entry?.ids.last.flatMap { id in copies.firstIndex { $0.event.id == id } }
        guard let kept = known ?? copies.firstIndex(where: { matches($0.event, draft) }) ?? (copies.count == 1 ? 0 : nil) else {
            // Any of them may be the one somebody has made something of.
            plan.strays += copies
            return
        }
        if !matches(copies[kept].event, draft) { plan.updates.append((copies[kept], draft)) }
        plan.found.append(copies[kept])
        for (index, copy) in copies.enumerated() where index != kept {
            if let entry, isOurs(copy, entry) { plan.deletes.append(copy) } else { plan.strays.append(copy) }
        }
    }

    /// Nothing is lost with it: we know it by its name, or there is nothing in it but the time and the mark.
    private func isOurs(_ copy: MirrorCopy, _ entry: Journal.Entry) -> Bool {
        if entry.ids.contains(copy.event.id) { return true }
        let isBare = normalize(copy.event.notes) == Marker.make(direction, hash: copy.hash) && normalize(copy.event.location).isEmpty
        return direction == .personalToCorp && isBare && copy.event.title == settings.blockTitle && copy.event.url == nil
    }

    /// The event these are copies of is gone. Returns those to be deleted.
    private func judge(_ copies: [MirrorCopy], _ hash: String, _ plan: inout Plan) -> [MirrorCopy] {
        guard let entry = journal.entry(direction, hash, in: targetCalendarID) else {
            plan.strays += copies
            return []
        }
        let inPlace = copies.filter { entry.isAtStart(of: $0.event) }
        plan.skipped += copies.count - inPlace.count
        plan.strays += inPlace.filter { !isOurs($0, entry) }
        return inPlace.filter { isOurs($0, entry) }
    }

    /// Nobody deletes most of a calendar in a moment, but an account that is being set up again looks like that. What is
    /// over does not count: some servers keep only what is ahead, and every weekend would bring a question.
    private func hasLostSources(_ orphans: [MirrorCopy], _ plan: Plan, isEmpty: Bool) -> Bool {
        if isEmpty { return !orphans.isEmpty }
        func ahead(_ mirrors: [MirrorCopy]) -> Int { mirrors.filter { $0.event.end > now }.count }
        let lost = ahead(orphans)
        return lost > settings.usualLosses && lost * 2 > lost + ahead(plan.found)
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

    /// Lenient comparison: servers rewrite notes (line endings, HTML) and drop URLs, so we compare
    /// notes without whitespace and ignore the URL. Prevents endless update loops.
    func matches(_ event: CalendarEvent, _ draft: EventDraft) -> Bool {
        if event.title != draft.title { return false }
        if abs(event.start.timeIntervalSince(draft.start)) > 1 { return false }
        if abs(event.end.timeIntervalSince(draft.end)) > 1 { return false }
        if event.isAllDay != draft.isAllDay { return false }
        if event.isBusy != draft.isBusy { return false }
        if normalize(event.location) != normalize(draft.location) { return false }
        if direction == .corpToPersonal && normalize(event.notes) != normalize(draft.notes) { return false }
        return true
    }

    private func normalize(_ text: String?) -> String {
        return (text ?? "").components(separatedBy: .whitespacesAndNewlines).joined()
    }
}
