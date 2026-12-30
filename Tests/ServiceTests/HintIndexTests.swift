import Foundation
import HintCore
import RecorderCore
import Testing
@testable import Ithildin

struct HintIndexTests {
    private func write(_ text: String, _ path: String, in folder: URL) throws {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func onlyWhatMayBeReadIsReadAndChangesAreSeen() async throws {
        let folder = URL(fileURLWithPath: try temporaryFolder().path.replacing("/var/", with: "/private/var/", maxReplacements: 1))
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("The dome waits for glass", "notes/dome.md", in: folder)
        try write("The dome code is 1234", "notes/private/dome.md", in: folder)
        try write("The dome talk", "recordings/talk.md", in: folder)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.md"), withDestinationURL: folder.appendingPathComponent("notes/private/dome.md"))
        let indexer = HintIndexer(limits: .init(freshness: 0))
        indexer.start(.init(places: [.init(path: folder.path)], closed: [folder.path + "/recordings"]))
        defer { indexer.stop() }
        // Asked before the notes are read, so it waits for them.
        #expect(await indexer.search(["dome"]).hits.map(\.file.path) == [folder.path + "/notes/dome.md"])
        try write("The dome has its glass", "notes/later.md", in: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("notes/dome.md"))
        try await Task.sleep(for: .seconds(1.1))
        #expect(await indexer.search(["dome"]).hits.map(\.file.name) == ["later.md"])
        #expect(await indexer.listing() == "\(folder.lastPathComponent)/notes/later.md\n")
    }

    /// A place full of code comes first, and there are more folders than anybody looks into.
    @Test func theTopOfEveryPlaceComesBeforeTheDepthOfAnother() async throws {
        let folder = URL(fileURLWithPath: try temporaryFolder().path.replacing("/var/", with: "/private/var/", maxReplacements: 1))
        defer { try? FileManager.default.removeItem(at: folder) }
        for number in 0..<40 { try write("The dome in the code", "code/a/b\(number)/c/note.md", in: folder) }
        try write("The dome is a task", "work/TASKS.md", in: folder)
        try write("The dome is a plan", "work/inner/plan.md", in: folder)
        let count = Shared(HintIndexer.Count()), indexer = HintIndexer(limits: .init(folders: 20)) { count.value = $0 }
        // The last one lies in another: its files belong to that.
        indexer.start(.init(places: ["code", "work", "work/inner"].map { .init(path: folder.path + "/" + $0) }))
        defer { indexer.stop() }
        let hits = await indexer.search(["dome"]).hits
        #expect(hits.map(\.file.name).sorted() == ["TASKS.md", "plan.md"] && Set(hits.map(\.file.root)) == [folder.path + "/work"])
        try await until { count.value.isComplete }
        #expect(count.value.read == 2 && count.value.isCut && count.value.foldersLeft > 0)
        // Nobody has chosen a main one: all of them tell what is where.
        try write(String(repeating: "x", count: 500), "code/CLAUDE.md", in: folder)
        try write("Tasks are in TASKS.md", "work/CLAUDE.md", in: folder)
        let plan = HintIndexer.Plan(places: [.init(path: folder.path + "/code"), .init(path: folder.path + "/work")])
        let map = ProjectList.map(HintSettings(), plan, names: "work/TASKS.md: Tasks", longest: 850)
        #expect(map.count <= 850 && map.hasPrefix("work/TASKS.md: Tasks\ncode/CLAUDE.md:\nxxx") && map.contains("work/CLAUDE.md:\nTasks are in TASKS.md"))
        // A piece too small to say anything is left out.
        #expect(ProjectList.map(HintSettings(), plan, names: "work/TASKS.md: Tasks", longest: 100) == "work/TASKS.md: Tasks\n")
    }

    @Test func ofTheRecordingsOnlyFinishedSummariesAreRead() async throws {
        let folder = URL(fileURLWithPath: try temporaryFolder().path.replacing("/var/", with: "/private/var/", maxReplacements: 1))
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = "talks/2026-12-01_10-00-00", running = "talks/2026-12-02_10-00-00-2"
        for (path, end) in [(old, Date() as Date?), (running, nil)] {
            try write("The dome is decided", path + "/summary.md", in: folder)
            for name in ["transcript.md", "notes.md"] { try write("The dome is talked about", path + "/" + name, in: folder) }
            try SessionStore.write(RecordingManifest(startedAt: Date(), endedAt: end, trigger: .manual, tracks: []), in: folder.appendingPathComponent(path))
        }
        try write("The dome elsewhere", "talks/other/summary.md", in: folder)
        let indexer = HintIndexer()
        indexer.start(.init(places: [.init(path: folder.path)], closed: [folder.path + "/talks"], recordings: folder.path + "/talks"))
        defer { indexer.stop() }
        let hits = await indexer.search(["dome"]).hits
        #expect(hits.map(\.file.path) == ["\(folder.path)/\(old)/summary.md"] && hits[0].file.label(isRussian: false, now: hits[0].file.day) == "2026-12-01_10-00-00, 1 December")
    }

    @Test func theProjectsOfClaudeCodeAreTakenAsTheirOwnerWants() throws {
        let folder = URL(fileURLWithPath: try temporaryFolder().path.replacing("/var/", with: "/private/var/", maxReplacements: 1))
        defer { try? FileManager.default.removeItem(at: folder) }
        let moon = folder.path + "/moon", crater = moon + "/crater", mars = folder.path + "/mars", home = folder.path + "/home"
        for path in ["moon/crater", "mars", "home/data"] { try write("Dome", path + "/note.md", in: folder) }
        try write(#"{"projects":{"\#(moon)":{},"\#(crater)":{},"\#(mars)":{},"\#(home)/data":{},"/nowhere/at/all":{}},"other":1}"#, "home/claude.json", in: folder)
        let list = ProjectList(home: homeFolder(URL(fileURLWithPath: home)), environment: [:], userHome: folder, recordings: nil)
        var settings = HintSettings()
        // Everything is in a folder for temporary things here, so nothing is taken by itself.
        #expect(list.folders(settings).map(\.path) == [mars, moon, crater] && list.plan(settings).places.isEmpty)
        settings.includedProjects = [moon, crater]
        settings.excludedProjects = [crater]
        settings.mainFolder = mars
        #expect(list.plan(settings) == .init(places: [.init(path: mars, isMain: true), .init(path: moon)], closed: [home, crater]))
        settings.knowsProjects = false
        #expect(list.plan(settings).places.map(\.path) == [mars])
    }

    /// By hand: `ITHILDIN_NOTES=<folder> swift test -c release --filter HintIndexTests`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ITHILDIN_NOTES"] != nil)) func howLongItTakes() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["ITHILDIN_NOTES"]), clock = ContinuousClock()
        let count = Shared(HintIndexer.Count()), indexer = HintIndexer { count.value = $0 }
        let built = await clock.measure {
            indexer.start(.init(places: [.init(path: folder)]))
            _ = await indexer.search(["moon"])
        }
        let first = await clock.measure { _ = await indexer.search(["dome", "glass", "status"]) }
        let second = await clock.measure { _ = await indexer.search(["telescope", "budget", "week"]) }
        print("notes", count.value, "read in", built, "asked in", first, second)
        indexer.stop()
    }
}
