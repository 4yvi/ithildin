import AppKit
import ClaudeCore
import Darwin
import Foundation
import IthildinKit
import Testing
@testable import Ithildin
@testable import NotchCore

private final class Here {}

/// A home in a temporary folder. The path of a socket must be short.
private func temporaryHome() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ith-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private var builtHelper: URL {
    Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent(HooksInstaller.marker)
}

/// The helper as Claude Code would run it.
private final class Hook {
    let process = Process()
    private let input = Pipe(), output = Pipe()
    private let begun = Date()

    init(_ event: String, home: URL, helper: URL = builtHelper) throws {
        process.executableURL = helper
        process.environment = ["ITHILDIN_HOME": home.path, "__CFBundleIdentifier": "example.narsil"]
        (process.standardInput, process.standardOutput) = (input, output)
        try process.run()
        // The helper may be gone before it has read everything.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? input.fileHandleForWriting.write(contentsOf: Data(event.utf8))
        try? input.fileHandleForWriting.close()
    }

    deinit { if process.isRunning { process.terminate() } }

    /// Reads while the helper prints: a pipe holds only a little.
    func collect() -> Task<Data, Never> {
        let file = output.fileHandleForReading
        return Task.detached { file.readDataToEndOfFile() }
    }

    /// What it has printed, how it has ended, and after how many seconds. The run loop goes on meanwhile.
    @MainActor
    func end() async throws -> (text: String, code: Int32, seconds: Double) {
        try await wait { !self.process.isRunning }
        let seconds = Date().timeIntervalSince(begun)
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (text, process.terminationStatus, seconds)
    }
}

private struct TooLong: Error {}

@MainActor
private final class Box { var messages: [HookServer.Message] = [] }

@MainActor
private func wait(_ isDone: @MainActor () -> Bool) async throws {
    let end = Date().addingTimeInterval(10)
    while !isDone() {
        if Date() > end { throw TooLong() }
        try await Task.sleep(for: .milliseconds(2))
    }
}

private func event(_ name: String, session: String = "a", _ more: String = "") -> String {
    #"{"session_id":"\#(session)","cwd":"/work/moon-base","hook_event_name":"\#(name)"\#(more)}"#
}

private let build = #","tool_name":"Bash","tool_input":{"command":"npm run build"}"#
private let rule = #","permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm run:*"}],"behavior":"allow","destination":"localSettings"}]"#

/// The real services in a temporary home, without a screen.
@MainActor
private final class Stage {
    let home: URL, live: LiveServices, model: IslandModel
    var canShow = true

    init() throws {
        home = try temporaryHome()
        live = LiveServices(home: HomeFolder(environment: ["ITHILDIN_HOME": home.path], applicationSupport: URL(fileURLWithPath: "/nowhere")))
        model = IslandModel(services: live.services)
        // A test does not have to look at the request first.
var time = Date()
        model.clock = {
            time += 10
            return time
        }
        live.claude.canShow = { [weak self] in self?.canShow == true }
        live.start()
    }

    func end() {
        live.stop()
        try? FileManager.default.removeItem(at: home)
    }

    var active: [StateID] { live.states.active }
    var sessions: [ClaudeSession] { live.claude.sessions }

    /// An event that needs no answer.
    func tell(_ text: String) async throws {
        let result = try await Hook(text, home: home).end()
        #expect(result.text.isEmpty && result.code == 0)
    }

    func ask(_ session: String = "a") async throws -> Hook {
        let hook = try Hook(event("PermissionRequest", session: session, build + rule), home: home)
        try await wait { self.sessions.contains { $0.id == session && $0.request != nil } }
        // It knows that it has to wait.
        try await Task.sleep(for: .milliseconds(500))
        #expect(hook.process.isRunning)
        return hook
    }

    /// Presses a button of the card.
    func press(_ title: Phrase) throws {
        let button = try #require(model.builder.content(of: .ask).buttons.first { $0.title == title(.en) }, "\(title)")
        model.perform(button.action)
    }
}

/// One after another: they measure time.
@Suite(.serialized)
@MainActor
struct ClaudeTests {
    // MARK: - The helper alone

    /// The helper gives up after less than half a second. On a busy Mac its process alone may need more than two to begin, so
    /// one quick run of five is enough: a busy Mac slows down some of them, a helper that waits too long is slow in all.
    private func expectSilentAndQuick(_ text: String, home: URL) async throws {
        var seconds: [Double] = []
        repeat {
            let result = try await Hook(text, home: home).end()
            #expect(result.text.isEmpty && result.code == 0)
            seconds.append(result.seconds)
        } while seconds.last! >= 2 && seconds.count < 5
        #expect(seconds.last! < 2, "\(seconds)")
    }

    @Test func withoutTheAppTheHelperIsSilentAndQuick() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for text in ["{}", "", event("Stop"), event("PermissionRequest", build), String(repeating: "x", count: 6_000_000)] {
            try await expectSilentAndQuick(text, home: home)
        }
    }

    /// An app that hangs takes connections, but says nothing.
    @Test func aHangingAppDoesNotKeepClaudeWaiting() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(file) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array((home.path + "/hook.sock").utf8)) }
        let isBound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        #expect(isBound == 0 && listen(file, 8) == 0)
        // The last one does not fit into the buffer of the socket.
        for text in [event("Stop"), event("PermissionRequest", build), event("Stop", #","x":"\#(String(repeating: "x", count: 1_000_000))""#)] {
            try await expectSilentAndQuick(text, home: home)
        }
    }

    // MARK: - All together

    @Test func theWholeWayOfAPermission() async throws {
        let stage = try Stage()
        defer { stage.end() }
        #expect(stage.active == [.idle])
        try await stage.tell(event("SessionStart", #","source":"startup""#))
        try await stage.tell(event("UserPromptSubmit"))
        try await wait { stage.active == [.work] }
        #expect(stage.sessions.first?.project == "moon-base" && stage.sessions.first?.host == "example.narsil")

        for (button, answer) in [(Phrase.allow, #""decision":{"behavior":"allow"}"#), (.deny, #""behavior":"deny""#), (.always, #""updatedPermissions":[{"type":"addRules""#)] {
            let hook = try await stage.ask()
            #expect(stage.active == [.ask])
            let content = stage.model.builder.content(of: .ask)
            #expect(content.detail == "moon-base" && content.quote == Quote("npm run build", rules: "“Always” in this project: Bash(npm run:*)"))
            try stage.press(button)
            let result = try await hook.end()
            #expect(result.text.contains(answer) && result.code == 0, "\(result.text)")
            #expect(try JSON(Data(result.text.utf8))["hookSpecificOutput"]?["hookEventName"]?.text == "PermissionRequest")
            #expect(stage.active == [.work])
        }
        try await stage.tell(event("Stop"))
        try await wait { stage.active == [.done] }
        #expect(stage.model.builder.content(of: .done).buttons.first?.title == Phrase.open(.en))
    }

    @Test func twoSessionsAtOnce() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let first = try await stage.ask("a"), second = try await stage.ask("b")
        #expect(stage.sessions.count == 2)
        // Each of them is heard: they are two things, though the state is one.
        let asked = stage.live.occasions
        #expect(asked.count == 2 && asked.allSatisfy { $0.action == .ask } && Set(asked.map(\.subject)) == ["a", "b"])
        // The one that came first stays in front, the answer goes to it alone.
        #expect(stage.model.builder.sessions.first?.id == "a")
        try stage.press(.deny)
        #expect(try await first.end().text.contains("deny"))
        #expect(second.process.isRunning && stage.model.builder.sessions.first?.id == "b")
        try stage.press(.allow)
        #expect(try await second.end().text.contains("allow"))
    }

    /// Whatever ends the wait, only a click gives a permission.
    @Test func nothingButAClickAllows() async throws {
        let stage = try Stage()
        defer { stage.end() }
        // Answered somewhere else: Claude Code ends the hook.
        let killed = try await stage.ask()
        killed.process.terminate()
        let result = try await killed.end()
        #expect(result.text.isEmpty && killed.process.terminationReason == .uncaughtSignal && result.code == SIGTERM)
        try await wait { stage.active == [.work] }

        let overtaken = try await stage.ask()
        try await stage.tell(event("PostToolUse", build))
        #expect(try await overtaken.end().text.isEmpty)

        // The part is switched off, or the notch is gone.
        let hidden = try await stage.ask()
        stage.canShow = false
        stage.live.claude.visibilityChanged()
        #expect(try await hidden.end().text.isEmpty)
        let unseen = try await Hook(event("PermissionRequest", build), home: stage.home).end()
        #expect(unseen.text.isEmpty && unseen.code == 0 && stage.sessions.first?.status == .question)

        stage.canShow = true
        let orphan = try await stage.ask()
        stage.live.stop()
        let last = try await orphan.end()
        #expect(last.text.isEmpty && last.code == 0)
    }

    @Test func theSocketIsPrivateAndBounded() async throws {
        let stage = try Stage()
        defer { stage.end() }
        func mode(_ path: String) throws -> Int? { try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int }
        let path = stage.home.path + "/hook.sock"
        #expect(try mode(path) == 0o600 && mode(stage.home.path) == 0o700)
        // Another copy of the app does not take the socket away.
        #expect(throws: HookServer.Problem.self) { try HookServer(folder: stage.home) { _ in }.start() }
        #expect(FileManager.default.fileExists(atPath: path))

        // Those who connect and say nothing cannot fill the server up for long.
        var files: [Int32] = []
        defer { files.forEach { close($0) } }
        for _ in 0..<(HookServer.mostConnections + 5) {
            let file = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            files.append(file)
        }
        try await Task.sleep(for: .milliseconds(2500))
        try await stage.tell(event("UserPromptSubmit"))
        try await wait { stage.active == [.work] }
    }

    /// What a crash has left behind is not in the way.
    @Test func aDeadSocketIsReplaced() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array((home.path + "/hook.sock").utf8)) }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(file)
        let server = HookServer(folder: home) { _ in }
        try server.start()
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: home.path + "/hook.sock"))
    }

    // MARK: - The notes of Claude Code

    /// Only small plain files of the sessions, whatever else lies in the folder.
    @Test func onlyTheFilesOfSessionsAreRead() throws {
        let home = try temporaryHome(), folder = SessionFolder(url: home, processes: Processes(begun: { $0 == 19 ? nil : Date() }, program: { _ in RunningProgram(id: "example.terminal", url: nil) }))
        defer { try? FileManager.default.removeItem(at: home) }
        func note(_ pid: Int) -> String { #"{"pid":\#(pid),"sessionId":"s\#(pid)","name":"Star map","startedAt":\#(Int(Date().timeIntervalSince1970 * 1000))}"# }
        func put(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: home.appendingPathComponent(name)) }
        try put("11.json", note(11))
        for name in ["12.key", "013.json", "+14.json", "1.json"] { try put(name, note(12)) }
        try put("15.json", note(15) + String(repeating: " ", count: SessionFolder.largest))
        try put("16.json", #"{"pid":16,"sess"#)
        try put("19.json", note(19))
        try FileManager.default.createSymbolicLink(atPath: home.path + "/17.json", withDestinationPath: home.path + "/11.json")
        #expect(mkfifo(home.path + "/18.json", 0o600) == 0)
        let found = folder.readAll()
        #expect(Set(found.keys) == [11, 15, 16, 17, 18] && found[16] == .unclear)
        #expect([15, 17, 18].allSatisfy { found[$0] == SessionReading.none })
        guard case .file(let file)? = found[11] else { throw TooLong() }
        #expect(file.name == "Star map" && file.host == "example.terminal")
        #expect(SessionFolder(url: home.appendingPathComponent("nowhere")).readAll().isEmpty)
        // 11 works for the hints, and 15 was started by one that does.
        var hidden = folder
        hidden.ours = { [11, 40] }
        hidden.processes.parent = { [15: 39, 39: 40, 16: 5][$0] }
        #expect(Set(hidden.readAll().keys) == [16, 17, 18] && hidden.read(11) == .none && hidden.isOurs(15) && !hidden.isOurs(16))
    }

    /// Sessions that were there before us are listed, but they are no news. Their names come along with the events.
    @Test func sessionsFromBeforeAreListed() async throws {
        let home = try temporaryHome(), sessions = home.appendingPathComponent("claude/sessions")
        defer { try? FileManager.default.removeItem(at: home) }
        let places = ClaudePlaces(
            home: HomeFolder(environment: ["ITHILDIN_HOME": home.path], applicationSupport: URL(fileURLWithPath: "/nowhere")),
            environment: ["CLAUDE_CONFIG_DIR": "/nowhere/else"], userHome: URL(fileURLWithPath: "/nowhere"), bundledHelper: builtHelper
        )
        #expect(places.sessions.path == sessions.path)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        // The parent of the helper is this very process.
        let pid = getpid(), now = Int(Date().timeIntervalSince1970 * 1000)
        func write(_ name: String, _ status: String) throws {
            let text = #"{"pid":\#(pid),"sessionId":"a","cwd":"/work/moon-base","name":"\#(name)","status":"\#(status)","startedAt":\#(now - 900_000),"statusUpdatedAt":\#(now - 60_000)}"#
            try Data(text.utf8).write(to: sessions.appendingPathComponent("\(pid).json"), options: .atomic)
        }
        try write("Star map", "busy")
        let begun = Date().addingTimeInterval(-901)
        let claude = ClaudeService(places: places, processes: Processes(begun: { _ in begun }, program: { _ in RunningProgram(id: "example.terminal", url: nil) }))
        defer { claude.stop() }
        claude.start()
        try await Task.sleep(for: .milliseconds(100))
        // Nobody has connected it.
        #expect(claude.sessions.isEmpty)
        _ = try claude.connect()
        try await wait { !claude.sessions.isEmpty }
        #expect(claude.sessions.first?.status == .working && claude.sessions.first?.host == "example.terminal" && claude.states.isEmpty)
        try write("Star map", "idle")
        claude.presentationChanged(.full)
        try await wait { claude.sessions.first?.status == .idle }
        #expect(claude.sessions.first?.workedAt != nil && claude.states.isEmpty)
        try write("Star map in colour", "busy")
        _ = try await Hook(event("Stop"), home: home).end()
        try await wait { claude.sessions.first?.name == "Star map in colour" }
        #expect(claude.sessions.count == 1 && Array(claude.states.keys) == [.done])
    }

    /// Only the choice: nothing is opened here.
    @Test func openLeadsToTheCopyAndTheTabOfTheSession() {
        let mine = URL(fileURLWithPath: "/copies/Mine.app"), first = URL(fileURLWithPath: "/copies/First.app")
        func target(_ id: String, pid: Int32? = 4242, parent: URL? = nil) -> HostTarget? {
            var session = ClaudeSession(id: "a", project: "moon-base", host: id, status: .done, updatedAt: Date())
            session.pid = pid
            return HostTarget(
                session, around: { $0 == 4242 && parent != nil ? RunningProgram(id: id, url: parent) : nil },
                named: { $0 == id ? RunningProgram(id: id, url: first) : nil }
            )
        }
        let narsil = target(HostTarget.narsil, parent: mine)
        #expect(narsil?.app == mine && narsil?.link?.absoluteString == "narsil://tab?pid=4242")
        let other = target("example.terminal", parent: mine)
        #expect(other?.app == mine && other?.link == nil)
        // Not among the parents, as under tmux.
        #expect(target("example.terminal")?.app == first)
        let unknown = target(HostTarget.narsil, pid: nil)
        #expect(unknown?.app == first && unknown?.link == nil)
    }

    // MARK: - Connecting

    /// Through the shell, the way Claude Code runs the line from its settings.
    @Test func theInstalledLineWorks() async throws {
        let stage = try Stage(), settings = stage.home.appendingPathComponent("claude/settings.json")
        defer { stage.end() }
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"model\": \"opus\"}".utf8).write(to: settings)
        let places = ClaudePlaces(
            home: HomeFolder(environment: ["ITHILDIN_HOME": stage.home.path], applicationSupport: URL(fileURLWithPath: "/nowhere")),
            environment: ["CLAUDE_CONFIG_DIR": "/nowhere/else"], userHome: URL(fileURLWithPath: "/nowhere"), bundledHelper: builtHelper
        )
        #expect(places.settings == settings)
        let claude = ClaudeService(places: places)
        #expect(try claude.connect() != nil && claude.hookStatus == .installed)

        let line = try #require(try JSON(Data(contentsOf: settings))["hooks"]?["Stop"]?.items?.first?["hooks"]?.items?.first?["command"]?.text)
        func run() throws -> Int32 {
            let shell = Process(), input = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", line]
            // Nothing tells the helper where the app is but its own place.
            shell.environment = ["HOME": "/nowhere"]
            shell.standardInput = input
            try shell.run()
            try input.fileHandleForWriting.write(contentsOf: Data(event("Stop").utf8))
            try input.fileHandleForWriting.close()
            shell.waitUntilExit()
            return shell.terminationStatus
        }
        #expect(try run() == 0)
        try await wait { stage.active == [.done] }
        // The app has been thrown away, its line stays harmless.
        try FileManager.default.removeItem(at: places.helper)
        #expect(try run() == 0)

        #expect(try claude.disconnect() != nil && claude.hookStatus == .notInstalled)
        #expect(try JSON(Data(contentsOf: settings)).compact == #"{"model":"opus"}"#)
    }

    @Test func theRealSettingsAreFoundOnlyWithoutAHome() {
        let user = URL(fileURLWithPath: "/Users/moon"), helper = URL(fileURLWithPath: "/x")
        let usual = HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/Users/moon/Library/Application Support"))
        let plain = ClaudePlaces(home: usual, environment: [:], userHome: user, bundledHelper: helper)
        #expect(plain.settings.path == "/Users/moon/.claude/settings.json")
        #expect(plain.command == #"h="$HOME/Library/Application Support/Ithildin/bin/ithildin-hook"; [ -x "$h" ] && exec "$h" || cat > /dev/null"#)
        let moved = ClaudePlaces(home: usual, environment: ["CLAUDE_CONFIG_DIR": "/conf"], userHome: user, bundledHelper: helper)
        #expect(moved.settings.path == "/conf/settings.json")
    }

    // MARK: - The notch

    /// A click meant for something else must not become a permission.
    @Test func aRequestHasToBeSeenFirst() async throws {
        let stage = try Stage()
        defer { stage.end() }
        var now = Date()
        stage.model.clock = { now }
        let hook = try await stage.ask()
        try stage.press(.allow)
        #expect(hook.process.isRunning && stage.active == [.ask])
        now += IslandModel.shortestLook + 0.01
        // The button of a request that is not there any more.
        stage.model.perform(.allow("999"))
        #expect(stage.active == [.ask])
        try stage.press(.allow)
        #expect(try await hook.end().text.contains("allow"))
    }

    /// Through the settings, without waiting for the notch: it may have no screen.
    @Test func switchingClaudeOffLetsTheHooksGo() async throws {
        let stage = try Stage()
        defer { stage.end() }
        var metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
        metrics.screenFrame.origin = CGPoint(x: -30_000, y: -30_000)
        _ = NSApplication.shared
        let controller = NotchController(panel: PanelHost(model: stage.model), tracker: ScreenTracker(fixed: metrics), stillness: true)
        defer { controller.islandWindow?.orderOut(nil) }
        AppDelegate.connect(stage.live, stage.model, controller)
        let hook = try await stage.ask()
        stage.model.settings.enabledParts.remove(.claude)
        #expect(stage.sessions.first?.request == nil && stage.sessions.first?.status == .question)
        let result = try await hook.end()
        #expect(result.text.isEmpty && result.code == 0)
    }

    /// An answer of this size does not fit into the socket at once.
    @Test(arguments: [true, false]) func aLongAnswerComesAsAWhole(isRead: Bool) async throws {
        let home = try temporaryHome(), box = Box()
        defer { try? FileManager.default.removeItem(at: home) }
        let server = HookServer(folder: home) { message in DispatchQueue.main.async { MainActor.assumeIsolated { box.messages.append(message) } } }
        try server.start()
        defer { server.stop() }
        let long = String(repeating: "x", count: 1_000_000)
        func asked() -> String? { if case .event(_, let request)? = box.messages.first { request } else { nil } }
        if isRead {
            let hook = try Hook(event("PermissionRequest", build), home: home), output = hook.collect()
            try await wait { asked() != nil }
            let request = try #require(asked())
            server.hold(request)
            server.answer(request, long)
            #expect(await output.value.count == long.count + 1)
            #expect(box.messages.count == 1)
            return
        }
        // This one never reads.
        let file = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(file) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array((home.path + "/hook.sock").utf8)) }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        let line = Array((#"{"v":1,"pid":99,"event":"# + event("PermissionRequest", build) + "}\n").utf8)
        #expect(write(file, line, line.count) == line.count)
        try await wait { asked() != nil }
        let request = try #require(asked())
        server.hold(request)
        server.answer(request, long)
        try await wait { box.messages.count == 2 }
        guard case .lost(let session)? = box.messages.last else { throw TooLong() }
        #expect(session == "a")
    }

    @Test func doneGoesAwayAndComesAgain() {
        var found: [StateID: Date] = [.done: Date()], expired: [StateID] = []
        let states = LiveStates(sources: [LiveStates.Source(states: { found }, expire: { expired.append($0) })])
        #expect(states.active == [.done])
        found[.work] = Date()
        #expect(states.active == [.work, .done])
        // It has been read in the panel, so it leaves with it.
        var open = Presentation()
        open.mode = .full
        states.presentationChanged(open)
        states.presentationChanged(Presentation())
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(expired == [.done])
        // Another session has finished: a new half a minute.
        found[.done] = Date()
        #expect(states.active == [.work, .done])
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(expired == [.done])
        found = [:]
        #expect(states.active == [.idle])
    }
}
