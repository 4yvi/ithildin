import Foundation
import Testing
@testable import RecorderCore

/// Only in a folder of its own.
private final class Place {
    let root: URL, outside: URL
    let now = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ithildin-files-\(UUID().uuidString)")
        (root, outside) = (base.appendingPathComponent("recordings"), base.appendingPathComponent("outside"))
        for folder in [root, outside] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    deinit { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    @discardableResult
    func session(
        _ name: String, ageDays: Double = 40, state: TranscriptionState? = .done, transcript: Bool = true, tracks: [String] = RetentionPolicy.audioFiles,
        ended: Bool = true, in parent: URL? = nil
    ) throws -> URL {
        let folder = (parent ?? root).appendingPathComponent(name), end = now - ageDays * 86_400
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in RetentionPolicy.audioFiles { try Data(count: 2000).write(to: folder.appendingPathComponent(file)) }
        try SessionStore.write(RecordingManifest(startedAt: end - 600, endedAt: ended ? end : nil, trigger: .manual, tracks: tracks), in: folder)
        if let state { SessionStore.write(TranscriptionStatus(state: state), in: folder) }
        if transcript { try Data("[00:01] Me: hello".utf8).write(to: folder.appendingPathComponent(SessionStore.transcriptFile)) }
        return folder
    }

    let day = 86_400.0
    var log: URL { root.deletingLastPathComponent().appendingPathComponent("due.json") }
    func clean(_ days: Int, _ now: Date) -> Int64 { RetentionCleaner.run(root: root, retentionDays: days, now: now, log: log) }
    func files(_ folder: URL) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }
    func hasSound(_ folder: URL) -> Bool { files(folder).isSuperset(of: RetentionPolicy.audioFiles) }
}

struct FilesTests {
    @Test func onlyOldSoundThatIsWrittenDownGoes() throws {
        let place = try Place()
        let old = try place.session("2026-01-01_10-00-00"), extra = old.appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: extra)
        let kept = [
            try place.session("2026-01-02_10-00-00", ageDays: 5), try place.session("2026-01-03_10-00-00", state: .failed),
            try place.session("2026-01-04_10-00-00", state: nil), try place.session("2026-01-05_10-00-00", transcript: false),
            try place.session("2026-01-06_10-00-00", ended: false), try place.session("Holiday")
        ]
        #expect(place.clean(0, place.now) == 0 && place.clean(0, place.now + place.day) == 0 && place.hasSound(old))
        #expect(RetentionCleaner.due(root: place.root, retentionDays: 30, now: place.now).map(\.lastPathComponent) == [old.lastPathComponent])
        #expect(place.clean(30, place.now - place.day) == 0 && place.hasSound(old))
        #expect(place.clean(30, place.now) == 4000)
        #expect(place.files(old) == ["manifest.json", "transcription.json", "transcript.md", "notes.txt"])
        #expect(SessionStore.manifest(in: old)?.audioDeletedAt == place.now)
        for folder in kept { #expect(place.hasSound(folder), "\(folder.lastPathComponent)") }
        #expect(place.clean(30, place.now) == 0)
    }

    /// It is being transcribed once more.
    @Test func soundThatIsReadStays() throws {
        let place = try Place(), folder = try place.session("2026-01-01_10-00-00"), hold = SoundHold()
        func clean(_ days: Double) -> Int64 {
            RetentionCleaner.run(root: place.root, retentionDays: 30, now: place.now + days * place.day, log: place.log, hold: hold)
        }
        hold.hold(folder.lastPathComponent)
        #expect(clean(0) == 0 && clean(1) == 0 && place.hasSound(folder) && SessionStore.manifest(in: folder)?.audioDeletedAt == nil)
        hold.release(folder.lastPathComponent)
        #expect(clean(2) == 4000)
    }

    /// Everything seems old for a moment. Only what is so on another day too may go.
    @Test func aClockThatJumpsDeletesNothing() throws {
        let place = try Place(), folder = try place.session("2026-01-02_10-00-00", ageDays: 5), year = 365 * place.day
        #expect(place.clean(30, place.now) == 0)
        #expect(place.clean(30, place.now + year) == 0 && place.clean(30, place.now + year + 3600) == 0)
        // It is right again: the earlier look does not count any more.
        #expect(place.clean(30, place.now + place.day) == 0)
        #expect(place.clean(30, place.now + year + 2 * place.day) == 0 && place.hasSound(folder))
        // Another folder begins anew, and so does a look from the future.
        #expect(RetentionCleaner.run(root: place.outside, retentionDays: 30, now: place.now, log: place.log) == 0)
        #expect(place.clean(30, place.now + 27 * place.day) == 0 && place.clean(30, place.now + 26 * place.day) == 0)
        #expect(place.clean(30, place.now + 28 * place.day) == 4000)
        // Without a memory nothing goes.
        try FileManager.default.removeItem(at: place.log)
        let other = try place.session("2026-01-03_10-00-00")
        #expect(place.clean(30, place.now) == 0 && place.hasSound(other))
    }

    @Test func linksLeadNowhere() throws {
        let place = try Place(), files = FileManager.default
        // A whole session elsewhere, linked into the folder.
        let elsewhere = try place.session("2026-01-01_10-00-00", in: place.outside)
        try files.createSymbolicLink(at: place.root.appendingPathComponent("2026-01-01_10-00-00"), withDestinationURL: elsewhere)
        // A track that is only a link.
        let session = try place.session("2026-01-02_10-00-00"), track = session.appendingPathComponent("me.m4a"), song = place.outside.appendingPathComponent("song.m4a")
        try Data(count: 5000).write(to: song)
        try files.removeItem(at: track)
        try files.createSymbolicLink(at: track, withDestinationURL: song)
        // A track the manifest does not know.
        let foreign = try place.session("2026-01-03_10-00-00", tracks: ["me.m4a"])

        #expect(place.clean(7, place.now - place.day) == 0 && place.clean(7, place.now) == 4000)
        #expect(place.hasSound(elsewhere) && files.fileExists(atPath: song.path))
        #expect(place.files(session).contains("me.m4a") && SessionStore.manifest(in: session)?.audioDeletedAt == nil)
        #expect(place.files(foreign).contains("others.m4a") && !place.files(foreign).contains("me.m4a"))
    }

    @Test func whatACrashHasCutOffGetsAnEnd() throws {
        let place = try Place(), files = FileManager.default
        let cut = try place.session("2026-01-01_10-00-00", ended: false), running = try place.session("2026-01-02_10-00-00", ended: false)
        let fresh = try place.session("2026-01-03_10-00-00", ended: false), whole = try place.session("2026-01-04_10-00-00")
        let last = place.now - 40 * 86_400 + 120
        for (folder, date) in [(cut, last), (running, last), (fresh, place.now - 2)] {
            for file in RetentionPolicy.audioFiles { try files.setAttributes([.modificationDate: date], ofItemAtPath: folder.appendingPathComponent(file).path) }
        }
        let before = SessionStore.manifest(in: whole)
        #expect(SessionStore.closeUnfinished(in: place.root, except: [running.lastPathComponent], now: place.now) == [cut.lastPathComponent])
        #expect(SessionStore.manifest(in: cut)?.endedAt == last)
        #expect(SessionStore.manifest(in: running)?.endedAt == nil && SessionStore.manifest(in: fresh)?.endedAt == nil)
        #expect(SessionStore.manifest(in: whole) == before)
    }

    @Test func aRecordingThatNeverBeganLeavesNothing() throws {
        let place = try Place(), manifest = RecordingManifest(startedAt: place.now, trigger: .manual, tracks: RetentionPolicy.audioFiles)
        let first = try SessionStore.create(in: place.root, manifest), second = try SessionStore.create(in: place.root, manifest)
        #expect(second.lastPathComponent == first.lastPathComponent + "-2")
        SessionStore.discard(first)
        try Data().write(to: second.appendingPathComponent("notes.txt"))
        SessionStore.discard(second)
        #expect(place.files(place.root) == [second.lastPathComponent] && place.files(second) == ["notes.txt"])
    }

    @Test func aRecordingThatBreaksTheAppIsLeftAlone() {
        func session(_ attempts: Int?) -> SessionInfo {
            SessionInfo(name: "a", endedAt: Date(), trackSizes: [5000], status: TranscriptionStatus(state: .transcribing, runID: "old", attempts: attempts))
        }
        #expect(SessionScanner.pending([session(nil)], currentRunID: "new") == ["a"])
        #expect(SessionScanner.pending([session(2)], currentRunID: "new") == ["a"])
        #expect(SessionScanner.pending([session(3)], currentRunID: "new").isEmpty)
    }

    @Test func theModelsOfMeetingReporterAreUsedInPlace() throws {
        let place = try Place(), own = place.root, old = place.outside, zeros = Data(count: 1000)
        let spec = ModelSpec(
            id: "x", fileName: "x.bin", url: ModelCatalog.vad.url, bytes: 1000,
            sha256: "541b3e9daa09b20bf85fa273e5cbd3e80185aa4ec298e765db87742b70138a53"
        )
        let locator = ModelLocator(own: own, others: [old])
        #expect(try locator.url(for: spec) == nil)
        try zeros.write(to: old.appendingPathComponent(spec.fileName))
        #expect(try locator.url(for: spec) == old.appendingPathComponent(spec.fileName))
        // Cut off in the middle, and of the right size with something else in it.
        for wrong in [Data(count: 500), Data(repeating: 1, count: 1000)] {
            try wrong.write(to: own.appendingPathComponent(spec.fileName))
            #expect(try locator.url(for: spec) == old.appendingPathComponent(spec.fileName))
        }
        // It is not read again while its size and date are the same, and it is once they are not.
        let file = old.appendingPathComponent(spec.fileName), date = Date(timeIntervalSince1970: 1_790_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        #expect(try locator.url(for: spec) == file)
        try Data(repeating: 2, count: 1000).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        #expect(try locator.url(for: spec, isCancelled: { true }) == file)
        try FileManager.default.setAttributes([.modificationDate: date + 1], ofItemAtPath: file.path)
        #expect(throws: CancellationError.self) { try locator.url(for: spec, isCancelled: { true }) }
        #expect(try locator.url(for: spec) == nil)
    }

    @Test func theSettingsOfMeetingReporter() throws {
        let settings = RecorderSettings(recordingsFolder: URL(fileURLWithPath: "/x/y"), suggestOnCall: false, retentionDays: 7, summarize: false)
        let data = try JSONEncoder().encode(settings), key = MeetingReporterImport.key
        #expect(MeetingReporterImport.read(nil) == .absent)
        #expect(MeetingReporterImport.read(["loginItemConfigured": true]) == .found(RecorderSettings()))
        #expect(MeetingReporterImport.read([key: data]) == .found(settings))
        for broken in ["text", Data("{".utf8), Data(#"{"retentionDays":"7"}"#.utf8), Data(#"{"retentionDays":1}"#.utf8)] as [Any] {
            #expect(MeetingReporterImport.read([key: broken]) == .unreadable)
        }
    }

    /// What Meeting Reporter has written has to be read, and the other way round.
    @Test func newFieldsAreOptional() throws {
        let old = try RecordingManifest.decode(Data(#"{"formatVersion":1,"startedAt":"2026-12-15T12:15:20Z","tracks":[],"trigger":"manual"}"#.utf8))
        #expect(old.eventID == nil && old.appName == nil)
        let text = String(decoding: try old.encoded(), as: UTF8.self)
        #expect(!text.contains("eventID") && !text.contains("appName"))
    }
}
