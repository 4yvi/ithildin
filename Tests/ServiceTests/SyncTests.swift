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
        settings: NotchCore.Settings = paired(), isOurs: Bool = true, mayWrite: Bool = true, isInstalled: Bool = true,
        delays: SyncService.Delays = .init(first: 0, settle: 0.02, echo: 0, between: 60, patience: 5)
    ) throws {
        folder = try temporaryFolder()
        let running = running, memory = ServiceMemory(home: homeFolder(folder))
        if isOurs { memory.set(.syncIsOurs) }
        programs = OtherPrograms(isRunning: { running.value.contains($0) }, isInstalled: { _ in isInstalled })
        calendar = CalendarService(store: store, settings: settings)
        let sync = SyncService(
            calendar: calendar, programs: programs, memory: memory, settings: settings, mayWrite: mayWrite, delays: delays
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
    stage.set(.calMirror, isRunning: true)
    try await stage.start()
    #expect(stage.sync.state == .standby(reason: "CalMirror") && stage.sync.syncTakeover == Takeover(app: "CalMirror", isRunning: true))
    #expect(try await stage.dryRun() == SyncReport(added: 2))
    stage.sync.syncNow(dryRun: false)
    stage.sync.countMirrored()
    stage.store.inner.changed()
    stage.sync.takeOverSync()
    try await until { stage.sync.mirroredCount != nil }
    stage.sync.removeAllMirrors()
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
    try await until { model.facts.mirroredCount == 2 }
    #expect(model.noticeText == Formatters(.en).removal(of: 2) && stage.copies.count == 2)
    model.removeMirrored()
    #expect(island.settings.isSyncPaused)
    try await until { model.facts.mirroredCount == 0 }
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
    #expect(settings.blockName == "Away" && settings.personalCalendarID.isEmpty)
}
