import CalendarCore
import Foundation
import IthildinKit
import SyncCore
@testable import Ithildin
@testable import NotchCore

struct Late: Error {}

/// Until it is so, as long as it takes on a busy Mac.
@MainActor
func until(within seconds: Double = 10, _ isDone: @MainActor () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !isDone() {
        if Date() > end { throw Late() }
        try await Task.sleep(for: .milliseconds(2))
    }
}

/// Something that is set by a test and read from any thread.
final class Shared<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: Value

    init(_ value: Value) { kept = value }

    var value: Value {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }

    func edit(_ change: (inout Value) -> Void) { lock.withLock { change(&kept) } }
}

/// Made-up calendars that write down what is done to them.
final class SpyStore: CalendarStore, @unchecked Sendable {
    let inner: MadeUpCalendars
    let writes = Shared<[String]>([]), requests = Shared(0)
    /// Called before every write, on the thread that writes.
    let onWrite = Shared<@Sendable (Int) -> Void>({ _ in })

    init(access: AccessState = .granted) {
        inner = MadeUpCalendars([
            CalendarInfo(id: "personal", title: "Home"), CalendarInfo(id: "work", title: "Office", account: "Moon", isWork: true),
            CalendarInfo(id: "team", title: "Team", isWork: true), CalendarInfo(id: "holidays", title: "Holidays", isWritable: false)
        ], access: access)
    }

    private func write(_ name: String) {
        onWrite.value(writes.value.count)
        writes.edit { $0.append(name) }
    }

    /// Minutes from now.
    func add(
        _ id: String, to calendar: String, in minutes: Double, for length: Double = 30, from now: Date = Date(), _ edit: (inout CalendarEvent) -> Void = { _ in }
    ) {
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 + minutes * 60).rounded())
        var event = CalendarEvent(
            id: id, key: "\(id)@\(Int(start.timeIntervalSince1970))", title: id, start: start, end: start.addingTimeInterval(length * 60)
        )
        edit(&event)
        inner.add(event, to: calendar)
    }

    var queue: DispatchQueue { inner.queue }
    var access: AccessState { inner.access }
    func calendars() -> [CalendarInfo] { inner.calendars() }
    @MainActor func watch(_ onChange: @escaping @MainActor () -> Void) { inner.watch(onChange) }
    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent] { try inner.events(in: calendarID, from: from, to: to) }

    func requestAccess(_ done: @escaping @MainActor () -> Void) {
        requests.edit { $0 += 1 }
        inner.set(access: .granted)
        inner.requestAccess(done)
    }

    func create(_ draft: EventDraft, in calendarID: String) throws -> String {
        write("create")
        return try inner.create(draft, in: calendarID)
    }

    func update(id: String, with draft: EventDraft, expecting: MirrorReference) throws {
        write("update")
        try inner.update(id: id, with: draft, expecting: expecting)
    }

    func delete(id: String, expecting: MirrorReference) throws {
        write("delete")
        try inner.delete(id: id, expecting: expecting)
    }
}

func paired() -> NotchCore.Settings {
    var settings = NotchCore.Settings()
    (settings.personalCalendarID, settings.workCalendarID) = ("personal", "work")
    settings.enabledParts.insert(.mirror)
    return settings
}

func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ith-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

func homeFolder(_ url: URL) -> HomeFolder {
    HomeFolder(environment: ["ITHILDIN_HOME": url.path], applicationSupport: URL(fileURLWithPath: "/nowhere"))
}
