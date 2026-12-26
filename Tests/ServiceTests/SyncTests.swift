import CalendarCore
import Foundation
import IthildinKit
import SyncCore
import Testing
@testable import Ithildin
@testable import NotchCore

/// The sync with made-up calendars and a made-up CalMirror.
@MainActor
private final class Stage {
    let folder: URL, store = SpyStore(), running = Shared<Set<OtherPrograms.Program>>([])
    let programs: OtherPrograms, calendar: CalendarService, sync: SyncService, states: LiveStates

    init(
        settings: NotchCore.Settings = paired(), isOurs: Bool = true, hasBegun: Bool = true, mayWrite: Bool = true, isInstalled: Bool = true,
        delays: SyncService.Delays = .init(first: 0, settle: 0.02, echo: 0, between: 60, patience: 5)
    ) throws {
        folder = try temporaryFolder()
        let running = running, memory = ServiceMemory(home: homeFolder(folder))
        if isOurs { memory.set(.syncIsOurs) }
        if isOurs && hasBegun { memory.set(.firstSyncIsDone) }
        programs = OtherPrograms(isRunning: { running.value.contains($0) }, isInstalled: { _ in isInstalled })
        calendar = CalendarService(store: store, settings: settings)
        let sync = SyncService(
            calendar: calendar, programs: programs, memory: memory, journal: JournalFile(url: folder.appendingPathComponent("mirrors.v1.json")),
            settings: settings, mayWrite: mayWrite, delays: delays
        )
        self.sync = sync
        states = LiveStates(sources: [LiveStates.Source(states: { sync.states }, expire: { _ in sync.forgetSynced() })])
        calendar.onStoreChange = { sync.calendarsChanged() }
        programs.onChange = { sync.programsChanged() }
    }

    func start() async throws {
        calendar.start()
        sync.start()
        try await until { self.calendar.access != .granted || !self.calendar.calendars.isEmpty }
    }

    func end() {
        sync.stop()
        calendar.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    func set(_ program: OtherPrograms.Program, isRunning: Bool) {
        running.edit { if isRunning { $0.insert(program) } else { $0.remove(program) } }
        programs.look()
    }

    func dryRun() async throws -> SyncReport {
        sync.syncNow(dryRun: true)
        try await until { self.sync.dryRunReport != nil }
        return try #require(sync.dryRunReport)
    }

    /// Long enough for a pass that must not come.
    func wait() async throws { try await Task.sleep(for: .milliseconds(250)) }

    var copies: [CalendarEvent] { ["personal", "work"].flatMap(store.inner.all).filter(\.isMirror) }
}

@MainActor
@Test func standbyNeverWrites() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    stage.store.add("b", to: "work", in: 120)
    let shown = [try stray("old")]
    stage.set(.calMirror, isRunning: true)
    try await stage.start()
    #expect(stage.sync.state == .standby(reason: "CalMirror") && stage.sync.syncTakeover == Takeover(app: "CalMirror", isRunning: true))
    #expect(try await stage.dryRun() == SyncReport(added: 2))
    stage.sync.syncNow(dryRun: false)
    stage.sync.findMirrored()
    stage.store.inner.changed()
    stage.sync.takeOverSync()
    try await until { stage.sync.mirrored != nil }
    #expect(!stage.sync.remove(shown))
    try await stage.wait()
    #expect(stage.store.writes.value.isEmpty)
    // It has quit: the part that was ours already goes on.
    stage.set(.calMirror, isRunning: false)
    try await until { stage.sync.lastReport == SyncReport(added: 2) }
    #expect(stage.store.writes.value == ["create", "create"] && stage.sync.syncTakeover == nil && stage.sync.state == .idle)
    #expect(try await stage.dryRun().isEmpty)
}

@MainActor
@Test func nothingIsWrittenBeforeTheTakeover() async throws {
    let stage = try Stage(isOurs: false)
    defer { stage.end() }
    for index in 0..<30 { stage.store.add("p\(index)", to: "personal", in: Double(index + 1) * 60) }
    try await stage.start()
    // Without a look at what will happen there is no takeover.
    stage.sync.takeOverSync()
    stage.sync.syncNow(dryRun: false)
    try await stage.wait()
    #expect(stage.store.writes.value.isEmpty && stage.sync.state == .standby(reason: ""))
    #expect(stage.sync.syncTakeover == Takeover(app: "CalMirror", isRunning: false))
    #expect(try await stage.dryRun() == SyncReport(added: 30))
    // Other rules, another look.
    stage.sync.settings.skipsFree = false
    stage.sync.takeOverSync()
    #expect(stage.sync.syncTakeover != nil)
    _ = try await stage.dryRun()
    stage.sync.takeOverSync()
    // The owner has agreed to these 30.
    try await until { stage.sync.lastReport == SyncReport(added: 30) }
    #expect(stage.copies.count == 30 && stage.sync.syncTakeover == nil)
    // Remembered.
    #expect(ServiceMemory(home: homeFolder(stage.folder)).has(.syncIsOurs))
}

/// A Mac that has never seen CalMirror still needs the click, but it is asked in other words.
@MainActor
@Test func withoutCalMirrorThePartIsSwitchedOn() throws {
    let stage = try Stage(isOurs: false, isInstalled: false)
    defer { stage.end() }
    #expect(stage.sync.syncTakeover?.isReplacement == false)
}

/// CalMirror comes back in the middle of a pass: not one more write, and no twins later.
@MainActor
@Test func calMirrorStopsAPassInTheMiddle() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<10 { stage.store.add("p\(index)", to: "personal", in: Double(index + 1) * 60) }
    let running = stage.running
    stage.store.onWrite.value = { if $0 == 3 { running.edit { $0.insert(.calMirror) } } }
    try await stage.start()
    try await until { stage.store.writes.value.count == 4 }
    try await stage.wait()
    #expect(stage.store.writes.value.count == 4 && stage.copies.count == 4 && stage.sync.state == .standby(reason: "CalMirror"))
    stage.programs.look()
    stage.set(.calMirror, isRunning: false)
    try await until { stage.sync.lastReport != nil }
    #expect(stage.sync.lastReport == SyncReport(added: 6) && stage.copies.count == 10 && Set(stage.copies.map(\.notes)).count == 10)
}

/// Pause in the middle works at once too.
@MainActor
@Test func pauseStopsAPass() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<10 { stage.store.add("p\(index)", to: "personal", in: Double(index + 1) * 60) }
    let gate = DispatchSemaphore(value: 0)
    stage.store.onWrite.value = { if $0 == 2 { gate.wait() } }
    try await stage.start()
    try await until { stage.sync.state == .running(done: 2, total: 10) }
    #expect(stage.states.active == [.sync])
    stage.sync.settings.isSyncPaused = true
    gate.signal()
    try await until { stage.sync.state == .paused }
    try await stage.wait()
    #expect(stage.copies.count == 3)
    // By hand it works while paused, as it did in CalMirror.
    stage.sync.syncNow(dryRun: false)
    try await until { stage.copies.count == 10 }
    // Switched off: neither.
    stage.store.add("late", to: "personal", in: 30)
    stage.sync.settings.isSyncPaused = false
    stage.sync.settings.enabledParts.remove(.mirror)
    stage.store.inner.changed()
    try await stage.wait()
    #expect(stage.copies.count == 10)
}

@MainActor
@Test func theFirstPassWaits() async throws {
    let stage = try Stage(delays: .init(first: 0.6, settle: 0, echo: 0, between: 60, patience: 5))
    defer { stage.end() }
    #expect(SyncService.Delays().first == 20)
    stage.store.add("a", to: "personal", in: 60)
    let begun = Date()
    try await stage.start()
    // Not even with a click.
    stage.sync.syncNow(dryRun: false)
    try await until { !stage.store.writes.value.isEmpty }
    #expect(Date().timeIntervalSince(begun) >= 0.6)
}

@MainActor
@Test func aLargePassAsks() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<26 { stage.store.add("p\(index)", to: "personal", in: Double(index + 1) * 60) }
    try await stage.start()
    try await until { stage.sync.state == .blocked(SyncReport(added: 26)) }
    // The usual button is not an answer to that.
    stage.sync.syncNow(dryRun: false)
    try await stage.wait()
    #expect(stage.store.writes.value.isEmpty && stage.sync.state == .blocked(SyncReport(added: 26)))

    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    model.refresh()
    #expect(model.facts.syncState == .blocked(SyncReport(added: 26)))
    model.allowBlockedSync()
    try await until { stage.sync.lastReport == SyncReport(added: 26) }
    #expect(stage.copies.count == 26 && stage.sync.state == .idle)
}

@MainActor
private func services(_ stage: Stage) -> Services {
    var services = NoServices.make()
    (services.calendar, services.sync, services.states) = (stage.calendar, stage.sync, stage.states)
    return services
}

@MainActor
@Test func removingLeavesTheOwnEvents() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    stage.store.add("b", to: "work", in: 120)
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 2) }
    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    island.onSettings = { stage.sync.settings = $0 }
    island.onChange = { model.refresh() }
    model.removeMirrored()
    // Too early, the number is not on the screen yet.
    model.removeMirrored()
    #expect(model.notice == .askRemoval)
    try await until { model.facts.mirrored?.count == 2 }
    #expect(model.noticeText == Formatters(.en).removal(of: 2) && stage.copies.count == 2)
    model.removeMirrored()
    #expect(island.settings.isSyncPaused)
    // Not a word of success before it is done.
    #expect(model.notice == .removing)
    try await until { model.notice == .removed }
    #expect(model.facts.removal == Removal(removed: 2))
    #expect(model.noticeText == Phrase.mirroredEventsRemoved(.en))
    try await stage.wait()
    #expect(stage.copies.isEmpty && stage.store.inner.all(in: "personal").count == 1 && stage.store.inner.all(in: "work").count == 1)
}

@MainActor
@Test func goodNewsOnlyAfterChanges() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    try await stage.start()
    try await until { stage.sync.lastReport != nil }
    #expect(stage.states.active == [.synced])
    stage.sync.forgetSynced()
    #expect(stage.states.active == [.idle])
    stage.sync.syncNow(dryRun: false)
    try await until { stage.sync.lastReport?.isEmpty == true }
    #expect(stage.states.active == [.idle])
}

private func stray(_ id: String) throws -> SyncCopy {
    let start = Date(timeIntervalSince1970: 1_800_000_000), mark = "[calmirror:p2c:0123456789abcdef]"
    return try #require(SyncCopy(event: CalendarEvent(id: id, key: id, title: "Busy", start: start, end: start, notes: mark), in: "work"))
}

/// The whole of the live services in a home of its own, with a real CalMirror running or not: never a write, and EventKit
/// is not there.
@MainActor
@Test func aHomeOfItsOwnOnlyMakesDryRuns() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(CalendarStores.current(home: homeFolder(folder)) is MadeUpCalendars)
    #expect(CalendarStores.current(home: homeFolder(folder)).access == .denied && !CountryLookup.current(home: homeFolder(folder)).usesNetwork)
    let day = #"""
    {"calendars": [{"id": "personal", "title": "Home"}, {"id": "work", "title": "Office", "isWork": true}],
     "events": [{"calendar": "work", "title": "Standup", "inMinutes": 10, "minutes": 30, "url": "https://meet.google.com/abc-defg-hij"},
                {"calendar": "personal", "title": "Gym", "inMinutes": 300, "minutes": 60}]}
    """#
    try Data(day.utf8).write(to: folder.appendingPathComponent("calendars.json"))
    try Data(#"{"status":"success","countryCode":"NL","query":"203.0.113.42"}"#.utf8).write(to: folder.appendingPathComponent("country.json"))
    ServiceMemory(home: homeFolder(folder)).set(.syncIsOurs)
    let programs = OtherPrograms(isRunning: { _ in false }, isInstalled: { _ in true })
    let live = LiveServices(home: homeFolder(folder), settings: paired(), programs: programs)
    let store = try #require(live.calendar.store as? MadeUpCalendars)
    live.start()
    defer { live.stop() }
    try await until { live.states.active == [.soon] && live.country.state == .known(code: "NL", ip: "203.0.113.42", previous: nil, changedAt: nil) }
    #expect(live.sync.state == .standby(reason: "") && live.sync.personalName == "Home")
    live.sync.syncNow(dryRun: true)
    try await until { live.sync.dryRunReport == SyncReport(added: 2) }
    live.sync.syncNow(dryRun: false)
    live.sync.takeOverSync()
    try await Task.sleep(for: .milliseconds(200))
    #expect(store.all(in: "work").count == 1 && store.all(in: "personal").count == 1)
}

// MARK: - What must not be lost

/// Nothing is written while the part is off, whatever is pressed. The dry run only reads.
@MainActor
@Test func aPartThatIsOffWritesNothing() async throws {
    var settings = paired()
    settings.enabledParts.remove(.mirror)
    let stage = try Stage(settings: settings)
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    stage.store.add("old", to: "work", in: 90) { $0.notes = "[calmirror:p2c:0123456789abcdef]" }
    try await stage.start()
    stage.sync.syncNow(dryRun: false)
    #expect(try await stage.dryRun() == SyncReport(added: 1, strays: 1))
    #expect(stage.sync.leftCopies.map(\.id) == ["old"] && !stage.sync.remove(stage.sync.leftCopies))
    stage.sync.findMirrored()
    try await until { stage.sync.mirrored == [] && stage.sync.otherCount == 1 }
    try await stage.wait()
    #expect(stage.store.writes.value.isEmpty)

    let new = try Stage(settings: settings, isOurs: false)
    defer { new.end() }
    try await new.start()
    _ = try await new.dryRun()
    new.sync.takeOverSync()
    #expect(new.sync.syncTakeover != nil)
}

/// Switched off in the middle of a removal it stops, and nobody says that everything is gone.
@MainActor
@Test func aRemovalMayBeInterrupted() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<6 { stage.store.add("p\(index)", to: "personal", in: Double(index + 1) * 60) }
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 6) }
    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    island.onSettings = { stage.sync.settings = $0 }
    island.onChange = { model.refresh() }
    model.removeMirrored()
    try await until { model.facts.mirrored?.count == 6 }
    let gate = DispatchSemaphore(value: 0)
    stage.store.onWrite.value = { if $0 == 7 { gate.wait() } }
    model.removeMirrored()
    try await until { stage.store.writes.value.count == 7 }
    stage.sync.settings.enabledParts.remove(.mirror)
    gate.signal()
    try await until { model.noticeText == Phrase.removalStopped(.en) }
    #expect(model.notice == .removing && model.facts.removal == nil && stage.copies.count == 4)
}

/// The removal of copies without an origin does not pause the sync: it has to go on by itself.
@MainActor
@Test func theSyncGoesOnAfterARemoval() async throws {
    let stage = try Stage(delays: .init(first: 0, settle: 0.02, echo: 60, between: 0.3, patience: 5))
    defer { stage.end() }
    stage.store.add("old", to: "work", in: 90) { $0.notes = "[calmirror:p2c:0123456789abcdef]" }
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(strays: 1) }
    #expect(stage.copies.count == 1)
    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    island.onChange = { model.refresh() }
    model.refresh()
    #expect(model.facts.leftCopies.map(\.id) == ["old"])
    model.remove(model.facts.leftCopies)
    try await until { model.notice == .removed }
    #expect(stage.copies.isEmpty)
    stage.store.add("a", to: "personal", in: 60)
    try await until { stage.copies.count == 1 }
}

/// The journal is a file without titles, for the owner only. When it is gone nothing is deleted.
@MainActor
@Test func theJournalIsKeptInAFile() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("Secret talk", to: "work", in: 60)
    stage.store.add("Other", to: "work", in: 120)
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 2) }
    let file = stage.folder.appendingPathComponent("mirrors.v1.json"), text = try String(contentsOf: file, encoding: .utf8)
    #expect(!text.contains("Secret") && text.contains("c2p:"))
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    #expect(!JournalFile(url: file).load().isEmpty)
    for broken in [Data("{".utf8), nil] {
        if let broken { try broken.write(to: file) } else { try FileManager.default.removeItem(at: file) }
        #expect(JournalFile(url: file).load().isEmpty)
    }
    stage.store.inner.edit(in: "work") { $0.removeAll { $0.title == "Other" } }
    stage.sync.syncNow(dryRun: false)
    try await until { stage.sync.lastReport == SyncReport(strays: 1) }
    #expect(stage.copies.count == 2)
}

@MainActor
@Test func aServerWithoutMarksIsExplained() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 1) }
    stage.store.inner.edit(in: "work") { for index in $0.indices { $0[index].notes = nil } }
    for _ in 0..<3 {
        stage.sync.syncNow(dryRun: false)
        try await until { stage.sync.state == .blocked(SyncReport(), because: .marksLost(1)) }
    }
    stage.sync.allowBlocked()
    try await until { stage.sync.state == .idle }
    #expect(stage.store.writes.value == ["create"])
}

/// An account that is being set up again: a question, and the click counts only for what was on the screen.
@MainActor
@Test func aCalendarThatIsSuddenlyEmptyAsks() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<8 { stage.store.add("c\(index)", to: "work", in: Double(index + 1) * 60) }
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 8) }
    stage.store.inner.edit(in: "work") { $0.removeAll() }
    stage.sync.syncNow(dryRun: false)
    try await until { stage.sync.state == .blocked(SyncReport(removed: 8), because: .sourcesGone) }
    try await stage.wait()
    #expect(stage.copies.count == 8)
    stage.sync.allowBlocked()
    try await until { stage.sync.lastReport == SyncReport(removed: 8) }
    #expect(stage.copies.isEmpty)
}

/// The day changes between the look and the click, or the first pass is interrupted: what is new is shown first.
@MainActor
@Test func theFirstPassAfterTheTakeoverIsTheOneThatWasShown() async throws {
    let stage = try Stage(isOurs: false)
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    try await stage.start()
    _ = try await stage.dryRun()
    stage.store.add("b", to: "personal", in: 120)
    stage.sync.takeOverSync()
    try await until { stage.sync.state == .blocked(SyncReport(added: 2), because: .notShown) }
    stage.sync.syncNow(dryRun: false)
    try await stage.wait()
    #expect(stage.store.writes.value.isEmpty)
    // CalMirror comes back after the first write. What is left of the plan is another plan.
    let running = stage.running
    stage.store.onWrite.value = { if $0 == 0 { running.edit { $0.insert(.calMirror) } } }
    stage.sync.allowBlocked()
    try await until { stage.store.writes.value.count == 1 && stage.sync.state == .standby(reason: "CalMirror") }
    stage.programs.look()
    stage.set(.calMirror, isRunning: false)
    try await until { stage.sync.state == .blocked(SyncReport(added: 1), because: .notShown) }
    stage.sync.allowBlocked()
    try await until { stage.sync.lastReport == SyncReport(added: 1) }
    // From now on it goes by itself.
    stage.store.add("c", to: "personal", in: 180)
    stage.sync.syncNow(dryRun: false)
    try await until { stage.copies.count == 3 }
}

/// Without a journal nothing could be told apart later, so nothing is written at all.
@MainActor
@Test func aJournalThatCannotBeSavedStopsTheSync() async throws {
    let stage = try Stage()
    defer { stage.end() }
    let file = stage.folder.appendingPathComponent("mirrors.v1.json")
    // A folder with something in it is in the way.
    try FileManager.default.createDirectory(at: file.appendingPathComponent("x"), withIntermediateDirectories: true)
    stage.store.add("a", to: "personal", in: 60)
    try await stage.start()
    for _ in 0..<2 {
        try await until { stage.sync.state == .failed(Phrase.journalNotSaved(.en)) }
        stage.sync.syncNow(dryRun: false)
        try await stage.wait()
    }
    #expect(stage.store.writes.value.isEmpty && stage.copies.isEmpty)
    try FileManager.default.removeItem(at: file)
    stage.sync.syncNow(dryRun: false)
    try await until { stage.copies.count == 1 }
    #expect(stage.sync.problem == nil)
}

/// What has changed since it was on the page stays, and nobody says that it was removed.
@MainActor
@Test func aRemovalOfNothingSaysSo() async throws {
    let stage = try Stage()
    defer { stage.end() }
    stage.store.add("old", to: "work", in: 90) { $0.notes = "[calmirror:p2c:0123456789abcdef]" }
    try await stage.start()
    try await until { stage.sync.leftCopies.count == 1 }
    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    island.onChange = { model.refresh() }
    model.refresh()
    stage.store.inner.edit(in: "work") { $0[0].title = "Mine" }
    // One with people is not tried, so it has not been refused either.
    let mark = "[calmirror:p2c:0123456789abcdef]", now = Date()
    let team = SyncCopy(event: CalendarEvent(id: "team", key: "team", title: "", start: now, end: now, notes: mark, attendees: 2), in: "work")
    model.remove(model.facts.leftCopies + [try #require(team)])
    try await until { model.notice == .removed }
    #expect(model.noticeText == Phrase.nothingRemoved(.en) && model.facts.removal == Removal(removed: 0, refused: 1))
    #expect(stage.copies.map(\.title) == ["Mine"])
}

/// Two questions, and a pass comes by itself before the second answer: the first one is not asked again.
@MainActor
@Test func anAnswerIsKeptUntilTheNextOne() async throws {
    let stage = try Stage()
    defer { stage.end() }
    for index in 0..<9 { stage.store.add("c\(index)", to: "work", in: Double(index + 1) * 60) }
    try await stage.start()
    try await until { stage.sync.lastReport == SyncReport(added: 9) }
    stage.store.inner.edit(in: "personal") { events in
        for index in events.indices where events[index].title == "c8" { events[index].notes = nil }
    }
    stage.store.inner.edit(in: "work") { $0.removeAll { $0.title != "c8" } }
    stage.sync.syncNow(dryRun: false)
    let lost = SyncReport(removed: 8)
    try await until { stage.sync.state == .blocked(lost, because: .marksLost(1)) }
    stage.sync.allowBlocked()
    try await until { stage.sync.state == .blocked(lost, because: .sourcesGone) }
    stage.store.inner.changed()
    stage.sync.syncNow(dryRun: false)
    try await stage.wait()
    #expect(stage.sync.state == .blocked(lost, because: .sourcesGone) && stage.copies.count == 8)
    stage.sync.allowBlocked()
    try await until { stage.sync.lastReport == lost }
}

/// Blocks at work keep their name when the language changes after the sync has been switched on.
@MainActor
@Test func theTakeoverKeepsTheNameOfTheBlocks() async throws {
    let stage = try Stage(isOurs: false)
    defer { stage.end() }
    stage.store.add("a", to: "personal", in: 60)
    try await stage.start()
    let island = IslandModel(services: services(stage), settings: paired()), model = SettingsModel(island: island)
    island.onSettings = { stage.sync.settings = $0 }
    island.onChange = { model.refresh() }
    model.takeOverSync()
    // Too early: nothing has been seen, nothing is kept.
    #expect(!island.settings.keepsBlockTitle)
    try await until { model.facts.dryRun != nil }
    model.takeOverSync()
    #expect(island.settings.keepsBlockTitle)
    try await until { stage.sync.lastReport == SyncReport(added: 1) }
    model.setLanguage(.ru)
    #expect(island.settings.blockTitle == "Busy" && island.settings.language == .ru)
    stage.sync.syncNow(dryRun: false)
    try await until { stage.sync.lastReport?.isEmpty == true }
    #expect(stage.store.writes.value == ["create"])
}

// MARK: - The settings of CalMirror

@MainActor
@Test func readsTheSettingsOfCalMirrorOnce() throws {
    let name = "ithildin-tests-\(UUID().uuidString)", domain = name + ".mirror"
    let ours = try #require(UserDefaults(suiteName: name)), theirs = try #require(UserDefaults(suiteName: domain))
    defer { for suite in [name, domain] { ours.removePersistentDomain(forName: suite) } }
    let kept: [String: Any] = ["personalID": "P-1", "corpID": "C-1", "corpToPersonal": false, "skipFree": false, "paused": true, "excludeKeywords": "gift, doctor"]
    for (key, value) in kept { theirs.set(value, forKey: key) }
    let real = HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere"))

    // Never from a home of its own.
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(ServiceMemory(home: homeFolder(folder), defaults: ours).migrated(NotchCore.Settings(), domain: domain) == nil)

    let memory = ServiceMemory(home: real, defaults: ours)
    let settings = try #require(memory.migrated(NotchCore.Settings(), domain: domain, isRussian: true))
    #expect(settings.personalCalendarID == "P-1" && settings.workCalendarID == "C-1" && settings.isSyncPaused)
    #expect(settings.mirrorsPersonalToWork && !settings.mirrorsWorkToPersonal && settings.skipsAllDay && !settings.skipsFree)
    // CalMirror names its blocks by the language of the system until it is told otherwise.
    #expect(settings.blockName == "Занято" && settings.excludedWords == "gift, doctor" && settings.language == .en)
    #expect(!memory.has(.syncIsOurs))
    #expect(memory.migrated(NotchCore.Settings(), domain: domain) == nil)
    #expect(theirs.dictionaryWithValues(forKeys: Array(kept.keys)) as NSDictionary == kept as NSDictionary)
}

@MainActor
@Test func aChoiceMadeHereIsNotReplaced() throws {
    let name = "ithildin-tests-\(UUID().uuidString)", domain = name + ".mirror"
    let ours = try #require(UserDefaults(suiteName: name))
    defer { for suite in [name, domain] { ours.removePersistentDomain(forName: suite) } }
    ours.setPersistentDomain(["personalID": "P-1", "corpID": "C-1", "blockTitle": ""], forName: domain)
    let real = HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere"))
    #expect(ServiceMemory(home: real, defaults: ours).migrated(paired(), domain: domain) == nil)
    var settings = NotchCore.Settings()
    Migration.calMirror(["blockTitle": "Away"], isRussian: true, into: &settings)
    #expect(settings.keepsBlockTitle && settings.blockName == "Away" && settings.personalCalendarID.isEmpty)
}
