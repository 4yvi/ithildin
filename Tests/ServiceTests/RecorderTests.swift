import CoreAudio
import AppKit
import AVFoundation
import CalendarCore
import Foundation
import IthildinKit
import NotchCore
import RecorderCore
import SoundCore
import Testing
@testable import Ithildin

private struct TooLong: Error {}

@MainActor
private func wait(_ seconds: Double = 10, _ isDone: @MainActor () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !isDone() {
        if Date() > end { throw TooLong() }
        try await Task.sleep(for: .milliseconds(2))
    }
}

private let zoom = "us.zoom.xos"

@MainActor
private final class FakeSignals: CallSignalling {
    var onSnapshot: (AudioSnapshot?) -> Void = { _ in }
    var isOn = false
    var now = AudioSnapshot()
    func start() { isOn = true }
    func stop() { isOn = false }
    func look() { onSnapshot(now) }
}

private struct NoMicrophone: Error {}

private final class FakeSound: SoundRecording, @unchecked Sendable {
    var fails = false, isRunning = false, opens = true
    var onEvent: @Sendable (SoundEvent) -> Void = { _ in }

    func start(in folder: URL, onEvent: @escaping @Sendable (SoundEvent) -> Void) async throws {
        self.onEvent = onEvent
        while !opens { try await Task.sleep(for: .milliseconds(2)) }
        for file in RetentionPolicy.audioFiles { try Data(count: 5000).write(to: folder.appendingPathComponent(file)) }
        if fails { throw NoMicrophone() }
        isRunning = true
    }

    func stop() async { isRunning = false }
    func stopNow() { isRunning = false }
    var silentFor = 0.0
}

/// Hears what it is told, or waits to be let go.
private final class FakeEngines: TextEngines, @unchecked Sendable {
    var missing: Set<SpeechModel> = [], waits = false, fails = false, summaryFails = false, summaryWaits = false
    var speech = Speech(model: "a model", segments: [TranscriptSegment(start: 1, end: 2, text: "The moon base is ready", speaker: .me)], language: "en")
    var wasStopped = false
    /// No model is on this Mac, and none can be brought.
    let isOffline = Shared(false), prepared = Shared<[SpeechModel]>([])
    /// What each transcript was asked for with.
    let choices = Shared<[SpeechChoice]>([])

    func canTranscribe(with model: SpeechModel) -> Bool { !missing.contains(model) }
    func languages(of model: SpeechModel) async -> [String] { [] }

    func prepare(_ model: SpeechModel, progress: @escaping @Sendable (Int) -> Void) async throws {
        prepared.edit { $0.append(model) }
        if isOffline.value { throw URLError(.notConnectedToInternet) }
    }

    func transcribe(_ folder: URL, tracks: [String], with choice: SpeechChoice, progress: @escaping SpeechProgress) async throws -> Speech {
        choices.edit { $0.append(choice) }
        progress(.transcribing, 50)
        while waits {
            do { try await Task.sleep(for: .milliseconds(5)) } catch {
                wasStopped = true
                throw error
            }
        }
        if fails { throw NoMicrophone() }
        return speech
    }

    func summarize(_ lines: [String], progress: @escaping SpeechProgress) async throws -> String {
        if summaryFails { throw NoMicrophone() }
        progress(.summarizing, 0)
        while summaryWaits { try await Task.sleep(for: .milliseconds(5)) }
        return "## " + lines.joined()
    }

    func settle() {}
}

/// Is over when the test says so.
private final class HeldPlayer: SoundPlaying {
    let done = Shared<(@Sendable () -> Void)?>(nil), limits = Shared<[Double?]>([])
    func play(_ pick: SoundPick, level: Double, limit: Double?, done: @escaping @Sendable () -> Void) {
        limits.edit { $0.append(limit) }
        self.done.value = done
    }
    func stop() {}
}

private final class FakeCalendar: MeetingLookup {
    var meeting: CurrentMeeting?
    func currentMeeting(at date: Date) -> CurrentMeeting? { meeting }
    func isMeetingOn(of call: OngoingCall, at date: Date) -> Bool { call.eventID != nil && call.eventID == meeting?.id }
}

/// The recorder with the notch behind it. Everything it touches is in a temporary folder.
@MainActor
private final class Stage {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ith-rec-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let signals = FakeSignals(), sound = FakeSound(), engines = FakeEngines(), calendar = FakeCalendar()
    var now = Date(timeIntervalSince1970: 1_790_000_000)
    var isOldRunning = false, access = AccessState.granted, asked = 0, opened: [URL] = [], revealed: [URL] = [], played: [URL] = []
    var hasCallAudio = true
    var free: Int64? = 50_000_000_000, oldSettings = MeetingReporterImport.absent
    private(set) var recorder: RecorderService!
    private(set) var model: IslandModel!
    var states: LiveStates!

    init(takeOver: Bool = true, hasPredecessor: Bool = true) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let access = SoundAccess(permissions: { [unowned self] in SoundPermissions(microphone: self.access, hasCallAudio: hasCallAudio) }, ask: { [unowned self] done in
            asked += 1
            done()
        })
        let memory = ServiceMemory(home: HomeFolder(environment: ["ITHILDIN_HOME": home.path], applicationSupport: home))
        if takeOver { memory.set(.recorderIsOurs) }
        let world = RecorderWorld(
            memory: memory, usualFolder: home.appendingPathComponent("Recordings"), onlyInside: home,
            signals: signals, makeSound: { [sound] _ in sound }, access: access, engines: engines,
            hasPredecessor: { hasPredecessor }, isOldAppRunning: { [unowned self] in isOldRunning },
            oldSettings: { [unowned self] in oldSettings }, freeSpace: { [unowned self] _ in free }, dueLog: home.appendingPathComponent("due.json"),
            now: { [unowned self] in now }, open: { [unowned self] in opened.append($0) },
            reveal: { [unowned self] in revealed.append($0) }, play: { [unowned self] in played.append($0) }
        )
        recorder = RecorderService(world: world, settings: Settings())
        recorder.meetings = calendar
        states = LiveStates(sources: [LiveStates.Source(states: { [unowned self] in recorder.states }, expire: { [unowned self] in if $0 == .ready { recorder.putSummaryOff() } })])
        var services = NoServices.make()
        (services.states, services.recorder) = (states, recorder)
        model = IslandModel(services: services)
        model.onSettings = { [unowned self] in recorder.settings = $0 }
        recorder.adopt = { [unowned self] in model.settings = $0 }
        recorder.begin()
    }

    func end() {
        recorder.end()
        try? FileManager.default.removeItem(at: home)
    }

    var recordings: URL { home.appendingPathComponent("Recordings") }
    var sessions: [URL] { SessionStore.sessionFolders(in: recordings) }
    var manifest: RecordingManifest? { sessions.first.flatMap(SessionStore.manifest) }
    var isRecording: Bool { if case .recording = recorder.phase { true } else { sound.isRunning } }

    /// The sound of a program for some seconds. Every change is looked at when it happens and when a wait is over.
    func sound(_ app: String?, usesInput: Bool = false, plays: Bool = true, seconds: Double) {
        signals.now = AudioSnapshot(processes: app.map { [AudioProcess(bundleID: $0, usesInput: usesInput, usesOutput: plays)] } ?? [], runningApps: Set(app.map { [$0] } ?? []))
        let end = now + seconds
        signals.look()
        while now < end {
            now += 1
            signals.look()
            // Instead of its timer.
            recorder.lookAtQuestion()
        }
    }

    /// The owner looks at the plan and agrees.
    func takeOver() async throws {
        recorder.planTakeover()
        try await wait { self.recorder.takeoverPlan != nil }
        recorder.takeOverRecording()
    }

    func call(_ app: String = zoom, seconds: Double = 25) { sound(app, usesInput: true, seconds: seconds) }

    func record() async throws {
        recorder.start()
        // The sound runs a moment before the recorder knows of it, and what happens in between would count as before the recording.
        try await wait { self.recorder.recordingFolder != nil }
    }

    func oldApp(isRunning: Bool) {
        isOldRunning = isRunning
        recorder.programsChanged()
    }
}

@Suite(.serialized)
@MainActor
struct RecorderTests {
    // MARK: - Taking over

    @Test func nothingHappensBeforeTheOwnerSaysSo() async throws {
        let stage = try Stage(takeOver: false)
        defer { stage.end() }
        #expect(!stage.signals.isOn && stage.recorder.recorderTakeover == Takeover(app: "Meeting Reporter", isRunning: false))
        stage.recorder.start()
        #expect(!stage.sound.isRunning && stage.sessions.isEmpty)
        stage.oldApp(isRunning: true)
        stage.recorder.planTakeover()
        stage.recorder.takeOverRecording()
        #expect(!stage.signals.isOn && stage.recorder.recorderTakeover?.isRunning == true)
        stage.oldApp(isRunning: false)
        #expect(!stage.signals.isOn && stage.recorder.takeoverPlan == nil)
        // Not without a look at what will happen.
        stage.recorder.takeOverRecording()
        #expect(!stage.signals.isOn)
        try await stage.takeOver()
        #expect(stage.signals.isOn && stage.recorder.recorderTakeover == nil)
        // The other one is back.
        stage.oldApp(isRunning: true)
        #expect(!stage.signals.isOn && stage.recorder.phase == .standby(reason: "Meeting Reporter"))
        stage.oldApp(isRunning: false)
        #expect(stage.signals.isOn)
    }

    @Test func aNewOwnerHasNothingToTakeOver() throws {
        let stage = try Stage(takeOver: false, hasPredecessor: false)
        defer { stage.end() }
        #expect(stage.signals.isOn && stage.recorder.recorderTakeover == nil)
    }

    @Test func theOldSettingsAreReadAnewEveryTime() throws {
        let name = "ithildin-test-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name)), domain = name + ".old"
        defer { [name, domain].forEach(defaults.removePersistentDomain) }
        let usual = HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere")), memory = ServiceMemory(home: usual, defaults: defaults)
        let old = RecorderSettings(recordingsFolder: URL(fileURLWithPath: "/x/meetings"), suggestOnCall: false, retentionDays: 90, summarize: false)
        defaults.setPersistentDomain(["settings.v1": try JSONEncoder().encode(old)], forName: domain)
        #expect(memory.oldRecorderSettings(domain: domain) == .found(old))
        defaults.setPersistentDomain(["settings.v1": "?"], forName: domain)
        #expect(memory.oldRecorderSettings(domain: domain) == .unreadable)
        // A home of its own never looks.
        let debug = ServiceMemory(home: HomeFolder(environment: ["ITHILDIN_HOME": "/nowhere/x"], applicationSupport: URL(fileURLWithPath: "/nowhere")), defaults: defaults)
        #expect(debug.oldRecorderSettings(domain: domain) == .absent)
    }

    /// A finished recording with sound and a transcript.
    private func old(_ days: Double, _ stage: Stage, in parent: URL? = nil) throws -> URL {
        let manifest = RecordingManifest(
            startedAt: stage.now - days * 86_400, endedAt: stage.now - days * 86_400 + 60, trigger: .manual, tracks: RetentionPolicy.audioFiles
        )
        let folder = try SessionStore.create(in: parent ?? stage.recordings, manifest)
        for file in RetentionPolicy.audioFiles { try Data(count: 3000).write(to: folder.appendingPathComponent(file)) }
        SessionStore.write(TranscriptionStatus(state: .done), in: folder)
        try Data("text".utf8).write(to: folder.appendingPathComponent("transcript.md"))
        return folder
    }

    /// 30 days at the first start, "always" when it is taken over: nothing may go.
    @Test func whatCountsAreTheSettingsAtTheMomentOfTakingOver() async throws {
        let stage = try Stage(takeOver: false)
        defer { stage.end() }
        let folder = try old(40, stage), other = stage.home.appendingPathComponent("Other")
        stage.oldSettings = .found(RecorderSettings(retentionDays: 30))
        stage.recorder.planTakeover()
        try await wait { stage.recorder.takeoverPlan != nil }
        #expect(stage.recorder.takeoverPlan == RecorderTakeoverPlan(keepAudioDays: 30, losingSound: 1))
        // The owner changes it over there and only then agrees: he is asked anew.
        stage.oldSettings = .found(RecorderSettings(recordingsFolder: other, suggestOnCall: false, retentionDays: 0, summarize: false))
        stage.recorder.takeOverRecording()
        #expect(stage.recorder.recorderTakeover != nil)
        try await wait { stage.recorder.takeoverPlan == RecorderTakeoverPlan(keepAudioDays: 0, losingSound: 0) }
        stage.recorder.takeOverRecording()
        let settings = stage.model.settings
        #expect(stage.recorder.recorderTakeover == nil && settings.keepAudioDays == 0 && !settings.offersToRecord && !settings.writesSummary)
        #expect(stage.recorder.folder.path == other.path)
        for _ in 0..<3 {
            stage.recorder.upkeep()
            try await Task.sleep(for: .milliseconds(100))
            stage.now += 86_400
        }
        #expect(SessionStore.size(of: "me.m4a", in: folder) == 3000)
    }

    @Test func unreadableSettingsDeleteNothing() async throws {
        let stage = try Stage(takeOver: false)
        defer { stage.end() }
        stage.oldSettings = .unreadable
        _ = try old(40, stage)
        try await stage.takeOver()
        #expect(stage.model.settings.keepAudioDays == 0 && stage.recorder.recorderNote == .oldSettingsUnreadable)
    }

    /// A setting that could not be kept must not be worked with.
    @Test func withoutTheSettingsNothingIsTakenOver() async throws {
        let stage = try Stage(takeOver: false)
        defer { stage.end() }
        stage.recorder.adopt = { _ in }
        stage.oldSettings = .found(RecorderSettings(retentionDays: 0))
        try await stage.takeOver()
        #expect(stage.recorder.recorderTakeover != nil && !stage.signals.isOn)
    }

    /// However soon the next cleaning would have been.
    @Test func aChangeGivesTimeToThink() async throws {
        let stage = try Stage()
        defer { stage.end() }
        func wait() -> Double { stage.recorder.upkeepTimer?.fireDate.timeIntervalSinceNow ?? 0 }
        #expect(wait() < 21)
        stage.model.settings.keepAudioDays = 7
        #expect(wait() > 59 && wait() < 61)
        stage.now += 50
        stage.model.settings.recordingsFolder = stage.home.path + "/Other"
        #expect(wait() > 59)
        // Meeting Reporter comes and goes in the meantime.
        stage.now += 10
        stage.oldApp(isRunning: true)
        stage.oldApp(isRunning: false)
        #expect(wait() > 49)
    }

    @Test func aDebugRunStaysInItsHome() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.model.settings.recordingsFolder = "/x/meetings"
        #expect(stage.recorder.folder == stage.recordings)
        stage.model.settings.recordingsFolder = stage.home.path + "/../elsewhere"
        #expect(stage.recorder.folder == stage.recordings)
        stage.model.settings.recordingsFolder = stage.home.path + "/Other"
        #expect(stage.recorder.folder.lastPathComponent == "Other")
    }

    // MARK: - Calls

    /// The calendar has to know since when he is in a call. The microphone alone says nothing about that.
    @Test func aCallKeepsItsBeginning() async throws {
        let stage = try Stage()
        defer { stage.end() }
        var changes = 0
        stage.recorder.onCall = { changes += 1 }
        stage.call()
        let since = try #require(stage.recorder.call?.since)
        #expect(changes == 1)
        // Muted for ten minutes, but the others are heard, and he speaks again.
        stage.sound(zoom, seconds: 600)
        #expect(stage.recorder.call?.since == since)
        stage.call()
        #expect(stage.recorder.call?.since == since && changes == 1)
        try await stage.record()
        #expect(changes == 2 && stage.recorder.call?.since == since)
        // Other headphones.
        stage.sound(zoom, plays: false, seconds: 5)
        stage.call()
        #expect(stage.recorder.call?.since == since)
        // Out of one meeting and into the next one.
        stage.sound(zoom, plays: false, seconds: 20)
        #expect(stage.recorder.call == nil)
        stage.calendar.meeting = CurrentMeeting(id: "b", title: "B")
        stage.call()
        let next = try #require(stage.recorder.call)
        #expect(next.since > since && next.eventID == "b")
        // After a minute the program is gone, and what comes is another call.
        stage.sound(zoom, plays: false, seconds: 5)
        #expect(stage.recorder.call == nil)
        stage.sound(nil, seconds: 65)
        stage.call()
        #expect(try #require(stage.recorder.call?.since) > next.since)
    }

    /// The hints have to know about a dictation too, which is no call. "Hey Siri" listens along with everybody.
    @Test func whoeverUsesTheMicrophoneIsNoticed() throws {
        let stage = try Stage()
        defer { stage.end() }
        var changes = 0
        stage.recorder.onMicrophone = { changes += 1 }
        stage.sound(nil, seconds: 1)
        #expect(stage.recorder.othersUseMicrophone == false && changes == 1)
        stage.sound("com.apple.CoreSpeech", usesInput: true, plays: false, seconds: 1)
        #expect(stage.recorder.othersUseMicrophone == false && changes == 1)
        stage.sound("com.example.dictation", usesInput: true, plays: false, seconds: 1)
        #expect(stage.recorder.othersUseMicrophone == true && !stage.recorder.isOnCall && changes == 2)
        // A call that is only beginning.
        stage.sound(zoom, usesInput: true, seconds: 1)
        #expect(stage.recorder.isOnCall && stage.recorder.call == nil && changes == 3)
    }

    /// The tab with the call is closed, and music plays in another one until the evening.
    @Test func musicInABrowserIsNoCall() throws {
        let stage = try Stage()
        defer { stage.end() }
        let chrome = "com.google.Chrome"
        stage.calendar.meeting = CurrentMeeting(id: "a", title: "A")
        stage.call(chrome)
        let since = try #require(stage.recorder.call?.since)
        // Muted while the meeting goes on.
        stage.sound(chrome, seconds: 1200)
        #expect(stage.recorder.call?.since == since && stage.recorder.isOnCall)
        stage.calendar.meeting = nil
        stage.sound(chrome, seconds: 2)
        #expect(stage.recorder.call == nil && !stage.recorder.isOnCall)
        // One without a meeting has five minutes. Speaking again is another call.
        stage.call(chrome)
        #expect(try #require(stage.recorder.call?.since) > since)
        stage.sound(chrome, seconds: 200)
        #expect(stage.recorder.isOnCall)
        stage.sound(chrome, seconds: 200)
        #expect(!stage.recorder.isOnCall)
    }

    @Test func aCallIsOfferedRecordedAndWrittenDown() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.calendar.meeting = CurrentMeeting(id: "7", title: "Moon base")
        #expect(stage.states.active == [.idle])
        stage.call(seconds: 2)
        #expect(stage.states.active == [.idle])
        stage.call()
        #expect(stage.states.active == [.offer] && stage.recorder.eventID == "7" && stage.recorder.phase == .offering)
        try await stage.record()
        #expect(stage.states.active == [.rec] && stage.manifest?.eventTitle == "Moon base" && stage.manifest?.appName == "Zoom")
        #expect(stage.manifest?.endedAt == nil && stage.manifest?.trigger == .callDetected)
        stage.call(seconds: 600)
        stage.recorder.stop()
        try await wait { stage.states.active.contains(.ready) && !stage.states.active.contains(.trans) }

        let folder = try #require(stage.sessions.first), row = try #require(stage.recorder.recent.first)
        #expect(!stage.sound.isRunning && row.title == "Moon base" && row.eventID == "7" && row.stage == .ready && row.minutes == 10)
        let transcript = try String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        #expect(transcript.hasPrefix("# Transcript: Moon base") && transcript.contains("[00:01] Me: The moon base is ready"))
        #expect(try String(contentsOf: folder.appendingPathComponent("summary.md"), encoding: .utf8).contains("## [00:01] Me: The moon base is ready"))
        #expect(SessionStore.status(in: folder)?.state == .done)

        let content = stage.model.builder.content(of: .ready)
        #expect(content.detail == "Moon base")
        var read: [String] = []
        stage.model.onRead = { read = [$0.rawValue, $1]; #expect($2 == nil) }
        stage.model.perform(try #require(content.buttons.first).action)
        #expect(read == ["summary", folder.lastPathComponent] && !stage.states.active.contains(.ready))
        // The call is still on, but it is not offered again.
        #expect(stage.states.active == [.call])
    }

    /// Another program takes the microphone for a moment while the owner is muted.
    @Test func aBrowserDoesNotTakeTheRecordingOver() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 12)
        stage.model.perform(.keepRecording)
        let running: Set<String> = [zoom, "com.google.Chrome"]
        for (seconds, speaks) in [(3, true), (300, false), (40, true), (300, false)] {
            stage.signals.now = AudioSnapshot(processes: [
                AudioProcess(bundleID: zoom, usesInput: false, usesOutput: true), AudioProcess(bundleID: speaks ? "com.google.Chrome" : nil, usesInput: speaks)
            ], runningApps: running)
            for _ in 0..<seconds {
                stage.signals.look()
                stage.now += 1
            }
            #expect(stage.states.active == [.rec] && stage.recorder.callName == "Zoom")
        }
        #expect(stage.sound.isRunning)
    }

    /// "Keep recording" answers to silence. The end of the call is another question.
    @Test func goingOnHoldsUntilTheCallIsOver() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 12)
        #expect(stage.states.active == [.stop])
        stage.model.perform(.keepRecording)
        stage.call()
        stage.sound(nil, seconds: 3)
        #expect(stage.states.active == [.stop] && stage.recorder.stopReason == .callIsOver)
        #expect(stage.model.builder.content(of: .stop).title == "The call is over. Stop recording?")
        stage.model.perform(.keepRecording)
        // Another program is another call: its end counts again.
        stage.call("com.google.Chrome")
        stage.sound("com.google.Chrome", seconds: 12)
        #expect(stage.states.active == [.stop])
        stage.sound(nil, seconds: 62)
        try await wait { !stage.sound.isRunning }
    }

    @Test func pressedEarlyItStillBelongsToTheCall() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call(seconds: 2)
        #expect(stage.states.active == [.idle])
        try await stage.record()
        #expect(stage.manifest?.appName == "Zoom" && stage.manifest?.trigger == .callDetected)
        stage.sound(nil, seconds: 62)
        try await wait { !stage.sound.isRunning }
    }

    @Test func aMutedMicrophoneDoesNotStopTheRecording() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 1)
        #expect(stage.states.active == [.rec])
        stage.sound(zoom, seconds: 1)
        #expect(stage.states.active == [.stop])
        // Nobody answers.
        stage.model.timedOut(.stop)
        stage.sound(zoom, seconds: 3600)
        #expect(stage.states.active == [.rec] && stage.sound.isRunning)
        // Speaking again and falling silent again is another question.
        stage.call()
        stage.sound(zoom, seconds: 12)
        #expect(stage.states.active == [.stop])
        stage.call()
        #expect(stage.states.active == [.rec] && stage.sound.isRunning)
    }

    /// The browser stays when its call is over. Without questions it takes the same time, so that a change of the
    /// headphones does not end the recording.
    @Test(arguments: [true, false], ["com.google.Chrome", nil]) func theEndOfTheCallStopsWithoutAnAnswer(asks: Bool, left: String?) async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.model.settings.asksWhenCallEnds = asks
        stage.call("com.google.Chrome")
        try await stage.record()
        stage.sound("com.google.Chrome", seconds: 20)
        #expect(stage.states.active == [asks ? .stop : .rec] && stage.recorder.stopReason == .silence)
        // All of the time counts from here.
        stage.sound(left, plays: false, seconds: 31)
        #expect(stage.states.active == [asks ? .stop : .rec] && stage.recorder.stopReason == (asks ? .callIsOver : .silence))
        #expect(stage.sound.isRunning)
        stage.sound(left, plays: false, seconds: 1)
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
        #expect(!stage.states.active.contains(.rec) && !stage.states.active.contains(.stop))
        // Nobody has said that he does not want the rest of it.
        stage.call("com.google.Chrome", seconds: 3)
        #expect(stage.states.active.contains(.offer))
    }

    @Test func soundThatComesBackHoldsTheEnd() async throws {
        let stage = try Stage()
        defer { stage.end() }
        var repeated = 0
        stage.model.onRepeated = { if $0 == .stop { repeated += 1 } }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 10)
        stage.sound(zoom, plays: false, seconds: 25)
        // The card that is open already has to begin its time anew.
        #expect(stage.recorder.stopReason == .callIsOver && repeated == 1)
        stage.sound(zoom, seconds: 40)
        #expect(stage.states.active == [.stop] && stage.recorder.stopReason == .silence)
        stage.sound(zoom, plays: false, seconds: 31)
        #expect(stage.recorder.stopReason == .callIsOver && repeated == 2)
        stage.sound(zoom, usesInput: true, plays: false, seconds: 0)
        #expect(stage.recorder.stopReason == .silence)
        stage.sound(zoom, usesInput: true, plays: false, seconds: 3)
        #expect(stage.states.active == [.rec] && stage.sound.isRunning)
        // While it is recorded somebody looks, whatever the system tells.
        #expect((stage.recorder.watchTimer?.fireDate.timeIntervalSinceNow ?? 99) < 3)
        stage.recorder.stop()
        stage.signals.look()
        #expect(stage.recorder.watchTimer == nil)
    }

    /// One answer is enough for one end, whether it comes before or after the last sound.
    @Test(arguments: [true, false]) func theOwnerHasTheLastWord(isEarly: Bool) async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        if isEarly { stage.sound(zoom, seconds: 5) } else { stage.sound(zoom, plays: false, seconds: 12) }
        #expect(stage.states.active == [.stop] && stage.recorder.stopReason == (isEarly ? .silence : .callIsOver))
        stage.model.perform(.keepRecording)
        stage.sound(zoom, plays: false, seconds: 50)
        stage.sound(zoom, seconds: 5)
        stage.sound(nil, seconds: 70)
        #expect(stage.states.active == [.rec])
        // Two hours later it is asked again, and nobody is there.
        stage.now += 7000
        stage.recorder.lookAtQuestion()
        #expect(stage.states.active == [.rec])
        stage.now += 200
        stage.recorder.lookAtQuestion()
        #expect(stage.states.active == [.stop] && stage.recorder.stopReason == .stillOn)
        stage.now += 31
        stage.recorder.lookAtQuestion()
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
    }

    /// Something that is not a call may be recorded too, a call in between does not end it.
    @Test func aRecordingWithoutACallIsAskedAboutEveryFourHours() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        #expect(stage.manifest?.trigger == .manual && stage.manifest?.appName == nil)
        stage.call()
        #expect(stage.states.active == [.rec] && stage.manifest?.appName == "Zoom")
        stage.sound(nil, seconds: 3600)
        #expect(stage.sound.isRunning && stage.states.active == [.stop] && stage.recorder.stopReason == .silence)
        stage.model.perform(.keepRecording)
        for _ in 0..<2 {
            stage.now += 4 * 3600
            stage.recorder.lookAtQuestion()
            #expect(stage.sound.isRunning && stage.recorder.stopReason == .stillOn)
            stage.model.perform(.keepRecording)
        }
        #expect(stage.states.active == [.rec])
    }

    /// The same program calls again after its first call was over: nobody is asked in the middle of the second one.
    @Test func aSecondCallOfTheSameProgramIsNotAskedAbout() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        for _ in 0..<2 {
            stage.sound(zoom, seconds: 12)
            #expect(stage.states.active == [.stop] && stage.recorder.stopReason == .silence)
            stage.model.perform(.keepRecording)
            // Muted for a while, and then it is over.
            stage.sound(zoom, seconds: 100)
            stage.sound(zoom, plays: false, seconds: 10)
            #expect(stage.recorder.stopReason == .callIsOver)
            stage.model.perform(.keepRecording)
            stage.call()
            stage.now += 3 * 3600
            stage.recorder.lookAtQuestion()
            #expect(stage.states.active == [.rec] && stage.sound.isRunning)
        }
    }

    /// The browser stays after its call. Whoever only listens is still in one, as long as something is heard.
    @Test(arguments: [true, false]) func aSilentCallIsAskedAboutAfterTwoHours(isHeard: Bool) async throws {
        let stage = try Stage(), browser = "com.google.Chrome"
        defer { stage.end() }
        stage.call(browser)
        try await stage.record()
        stage.sound(browser, seconds: 12)
        if isHeard { stage.model.perform(.keepRecording) } else { stage.model.timedOut(.stop) }
        stage.signals.now = AudioSnapshot(processes: [AudioProcess(bundleID: browser, usesInput: false, usesOutput: true)], runningApps: [browser])
        stage.sound.silentFor = isHeard ? 60 : 7200
        stage.now += 2 * 3600
        stage.recorder.lookAtQuestion()
        #expect(stage.states.active == [isHeard ? .rec : .stop])
        // Now the call is over there too.
        stage.sound.silentFor = 7200
        stage.now += 900
        stage.recorder.lookAtQuestion()
        if isHeard {
            #expect(stage.recorder.stopReason == .stillOn && stage.sound.isRunning)
            stage.now += 31
            stage.recorder.lookAtQuestion()
        }
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
    }

    @Test func aCallThatFallsSilentBeforeTheSoundIsThereIsAskedAbout() async throws {
        let stage = try Stage(), browser = "com.google.Chrome"
        defer { stage.end() }
        stage.call(browser)
        stage.sound.opens = false
        stage.recorder.start()
        stage.sound(browser, seconds: 12)
        stage.sound.opens = true
        try await wait { stage.recorder.recordingFolder != nil }
        stage.sound.silentFor = 7200
        stage.now += 2 * 3600
        stage.recorder.lookAtQuestion()
        stage.recorder.lookAtQuestion()
        try await wait { stage.recorder.stopReason == .stillOn }
        #expect(RecordingItem(model: stage.model) {}.makeMenu().items.map(\.title)
            == ["Keep recording\t⌃⌥⇧R", "Stop recording\t⌃⌥R", "Without an answer it stops in 30 seconds", "Settings\t⌃⌥,"])
    }

    @Test func aCallThatIsOverBeforeTheSoundIsThereIsAskedAboutAtOnce() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        stage.sound.opens = false
        stage.recorder.start()
        stage.sound(nil, seconds: 70)
        stage.sound.opens = true
        try await wait { stage.states.active == [.stop] }
        #expect(stage.recorder.stopReason == .callIsOver)
    }

    /// Nothing is learned from it about the call that follows. The same message does not ask twice.
    @Test func aDeclinedCallIsNotOfferedAfterEveryMute() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        stage.model.perform(.notNow)
        for _ in 0..<3 {
            stage.sound(zoom, seconds: 5)
            stage.call()
            #expect(stage.states.active == [.call])
        }
    }

    @Test func theEndIsAskedAboutAfterAShortPauseToo() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 5)
        stage.recorder.keepRecording()
        stage.sound(zoom, plays: false, seconds: 5)
        stage.sound(zoom, seconds: 70)
        #expect(stage.states.active == [.rec])
        stage.sound(zoom, plays: false, seconds: 5)
        #expect(stage.recorder.stopReason == .callIsOver && stage.states.active == [.stop])
    }

    @Test func aDeclinedVoiceMessageDoesNotSilenceTheNextCall() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.sound(zoom, usesInput: true, plays: false, seconds: 9)
        #expect(stage.states.active == [.idle])
        stage.sound(zoom, usesInput: true, plays: false, seconds: 1)
        #expect(stage.states.active == [.offer])
        stage.model.timedOut(.offer)
        stage.sound(zoom, usesInput: true, plays: false, seconds: 30)
        #expect(stage.states.active == [.call])
        stage.sound(zoom, plays: false, seconds: 5)
        stage.call(seconds: 3)
        #expect(stage.states.active == [.offer])
    }

    @Test func aDeclinedCallIsNotOfferedAgain() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        stage.model.perform(.notNow)
        stage.call(seconds: 60)
        #expect(stage.states.active == [.call])
        stage.sound(zoom, seconds: 30)
        #expect(stage.states.active == [.idle])
        // Unmuted for a word it is still the same call.
        for _ in 0..<2 {
            stage.call(seconds: 10)
            #expect(stage.states.active == [.call])
            stage.sound(zoom, seconds: 30)
        }
        // Another meeting of the calendar in the same program.
        stage.calendar.meeting = CurrentMeeting(id: "8", title: "Next one")
        stage.call()
        #expect(stage.states.active == [.offer])
        stage.model.perform(.notNow)
        stage.call(seconds: 60)
        // A long time later it is a new call.
        stage.sound(zoom, seconds: 400)
        stage.call()
        #expect(stage.states.active == [.offer])
        // The setting is switched off under the eyes.
        stage.model.settings.offersToRecord = false
        #expect(stage.states.active == [.call])
    }

    /// The microphone hears the loudspeakers, so it waits for the end of the sound. Muted is still on the call.
    @Test func theSoundOfTheBeginningIsOverBeforeTheMicrophoneIsOn() async throws {
        let stage = try Stage(), player = HeldPlayer(), sounds = SoundService(player: player, settings: Settings())
        defer { stage.end() }
        stage.recorder.beforeRecording = { await sounds.beforeRecording() }
        stage.call()
        #expect(stage.states.active == [.offer] && stage.recorder.isOnCall)
        stage.recorder.start()
        try await wait { player.done.value != nil }
        #expect(!stage.sound.isRunning && stage.states.active == [.rec])
        player.done.value?()
        try await wait { stage.sound.isRunning }

        stage.recorder.stop()
        stage.sound(zoom, seconds: 10)
        #expect(stage.recorder.callName == nil && stage.recorder.isOnCall)
        stage.sound(nil, seconds: 70)
        #expect(!stage.recorder.isOnCall)
    }

    @Test func stoppedDuringItsSoundItLeavesNothing() async throws {
        let stage = try Stage(), player = HeldPlayer(), sounds = SoundService(player: player, settings: Settings())
        defer { stage.end() }
        var wasAwaited = false
        stage.recorder.beforeRecording = {
            await sounds.beforeRecording()
            wasAwaited = true
        }
        stage.recorder.start()
        try await wait { player.done.value != nil }
        #expect(stage.sessions.count == 1)
        stage.recorder.stop()
        #expect(stage.states.active == [.idle] && stage.sessions.isEmpty)
        player.done.value?()
        try await wait { wasAwaited }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!stage.sound.isRunning && stage.sessions.isEmpty && stage.recorder.recorderNote == nil)
        // The next one is not affected.
        stage.recorder.beforeRecording = nil
        try await stage.record()
    }

    /// Neither a device that hangs nor a sound that is switched off holds up the recording.
    @Test func theRecordingDoesNotWaitForLong() async {
        let player = HeldPlayer(), sounds = SoundService(player: player, settings: Settings()), began = Date()
        await sounds.beforeRecording()
        #expect(player.limits.value == [SoundService.longestStart] && Date().timeIntervalSince(began) < 5)
        sounds.settings.sounds[.recording].isOn = false
        await sounds.beforeRecording()
        #expect(player.limits.value.count == 1)
    }

    // MARK: - Trouble

    @Test func withoutPermissionOrMicrophoneNothingIsLeft() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.access = .denied
        stage.recorder.start()
        #expect(stage.asked == 1 && stage.sessions.isEmpty && stage.recorder.recorderNote == .recorderNeedsAccess)
        (stage.access, stage.hasCallAudio) = (.granted, false)
        #expect(stage.recorder.soundAccess == .unknown && stage.recorder.lacksOnlyCallAudio)
        stage.hasCallAudio = true
        #expect(stage.recorder.soundAccess == .granted && !stage.recorder.lacksOnlyCallAudio)
        stage.sound.fails = true
        stage.recorder.start()
        try await wait { stage.recorder.recorderNote == .cannotRecord }
        #expect(stage.sessions.isEmpty && stage.states.active == [.idle])
        stage.sound.fails = false
        try await stage.record()
        #expect(stage.recorder.recorderNote == nil)
    }

    /// The microphone may be on before everything else is.
    @Test func itIsShownAndCanBeStoppedFromTheFirstMoment() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.sound.opens = false
        stage.recorder.start()
        #expect(stage.states.active == [.rec] && stage.recorder.running != nil)
        stage.recorder.stop()
        #expect(stage.states.active == [.rec])
        stage.sound.opens = true
        try await wait { stage.manifest?.endedAt != nil }
        #expect(!stage.sound.isRunning && !stage.states.active.contains(.rec))
    }

    @Test func oneSideIsEnoughButItIsSeen() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        #expect(stage.model.builder.content(of: .rec).mark == .eq)
        for (event, trouble) in [
            (SoundEvent.lost(.call), Phrase.callIsLost), (.lost(.microphone), .nothingIsHeard), (.back(.call), .microphoneIsLost), (.back(.microphone), nil)
        ] {
            stage.sound.onEvent(event)
            try await wait { stage.recorder.recordingTrouble == trouble }
            let content = stage.model.builder.content(of: .rec)
            #expect(stage.states.active == [.rec] && content.mark == (trouble == nil ? .eq : .bang) && stage.sound.isRunning)
            if let trouble { #expect(content.detail == trouble(.en)) }
        }
    }

    @Test(arguments: [true, false]) func whatCannotBeWrittenIsClosedAndTold(answers: Bool) async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        stage.now += 90
        stage.sound.onEvent(.cannotWrite)
        stage.sound.onEvent(.cannotWrite)
        try await wait { stage.manifest?.endedAt != nil && !stage.sound.isRunning && stage.states.active.contains(.ready) }
        #expect(stage.manifest?.duration == 90 && stage.sessions.first.map { SessionStore.size(of: "me.m4a", in: $0) } == 5000)
        #expect(stage.states.active.contains(.stop) && stage.recorder.phase == .idle)
        let content = stage.model.builder.content(of: .stop)
        #expect(content.title == "The recording has stopped" && content.detail == Phrase.recordingCutOff(.en))
        if !answers {
            // The card goes, the mark stays.
            stage.model.timedOut(.stop)
            #expect(stage.states.active.contains(.call) && stage.model.builder.content(of: .call) == content)
            stage.recorder.declineOffer()
            #expect(stage.states.active.contains(.call))
        }
        stage.model.perform(content.buttons[1].action)
        #expect(!stage.states.active.contains(.stop) && !stage.states.active.contains(.call))
        try await stage.record()
        #expect(stage.recorder.recorderNote == nil && stage.states.active.contains(.rec))
    }

    /// The menu of the system has its own button. The owner knows what he has done.
    @Test func stoppedInTheMenuOfTheSystemItStopsAltogether() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        stage.sound.onEvent(.stoppedByOwner)
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
        #expect(!stage.states.active.contains(.stop) && !stage.states.active.contains(.rec) && stage.recorder.recorderNote == nil)
    }

    @Test func aFullDisk() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.free = 400_000_000
        stage.recorder.start()
        #expect(stage.recorder.recorderNote == .diskIsFull && stage.sessions.isEmpty && stage.states.active == [.idle])
        // Not every disk tells.
        stage.free = nil
        try await stage.record()
        stage.free = 200_000_000
        stage.recorder.lookAtSpace()
        #expect(stage.states.active == [.rec])
        stage.free = 100_000_000
        stage.recorder.lookAtSpace()
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
        #expect(stage.states.active.contains(.stop) && stage.recorder.recorderNote == .diskIsFullStopped)
        #expect((RecorderWorld.freeSpace(stage.home.appendingPathComponent("not/there")) ?? 0) > 0)
    }

    @Test func aTranscriptWithoutASummaryIsReady() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.summaryFails = true
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.states.active == [.ready] }
        let row = try #require(stage.recorder.recent.first), folder = try #require(stage.sessions.first)
        #expect(row.stage == .ready && row.summaryProblem != nil && SessionStore.status(in: folder)?.state == .done)
        #expect(stage.model.builder.content(of: .ready).title == "Transcript ready")
        // Again, and whatever the settings say.
        stage.engines.summaryFails = false
        stage.model.settings.writesSummary = false
        stage.recorder.transcribe(row.id)
        try await wait { stage.recorder.recent.first.map { $0.stage == .ready && $0.summaryProblem == nil } == true }
        #expect(SessionStore.hasText("summary.md", in: folder))
    }

    /// The window reads, plays and shows only what lies in a folder of ours.
    @Test func theFilesOfARecording() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.states.active == [.ready] }
        let recorder = try #require(stage.recorder), folder = try #require(stage.sessions.first), name = folder.lastPathComponent, files = FileManager.default
        guard case .text(let text, isWhole: true) = await recorder.read(.transcript, of: name, limit: 10_000) else { return #expect(Bool(false)) }
        #expect(text.contains("Me: The moon base is ready"))
        // The beginning ends with a line, and no byte breaks anything.
        try (Data("one\ntwo\n".utf8) + Data([0xFF, 0xD0])).write(to: folder.appendingPathComponent("transcript.md"))
        #expect(await recorder.read(.transcript, of: name, limit: 6) == .text("one\n", isWhole: false))
        #expect(await recorder.read(.transcript, of: name, limit: 100) == .text("one\ntwo\n\u{FFFD}\u{FFFD}", isWhole: true))
        #expect(recorder.play(.me, of: name) && stage.played.map(\.lastPathComponent) == ["me.m4a"])
        recorder.showInFinder(name, .transcript)
        #expect(stage.revealed.map(\.lastPathComponent) == ["transcript.md"])

        // Links lead out of the recordings, and the others are none of ours.
        let secret = stage.home.appendingPathComponent("secret"), link = "2020-01-01_10-00-00"
        try Data(count: 5000).write(to: secret)
        for file in ["summary.md", "others.m4a"] {
            try files.removeItem(at: folder.appendingPathComponent(file))
            try files.createSymbolicLink(at: folder.appendingPathComponent(file), withDestinationURL: secret)
        }
        #expect(await recorder.read(.summary, of: name, limit: 100) == .nothing && !recorder.play(.others, of: name))
        #expect(SessionStore.text("summary.md", in: folder, limit: 100) == nil)
        try files.createSymbolicLink(at: stage.recordings.appendingPathComponent(link), withDestinationURL: folder)
        for id in [link, "../" + name, "2020-01-02_10-00-00", ""] {
            #expect(await recorder.facts(of: id) == nil)
            #expect(await recorder.read(.transcript, of: id, limit: 100) == .nothing && !recorder.play(.me, of: id))
            recorder.showInFinder(id, .summary)
        }
        #expect(stage.opened.map(\.lastPathComponent) == Array(repeating: "Recordings", count: 4) && stage.played.count == 1)
    }

    /// The window is open while the recording is being written down, and stays open when its folder goes.
    @Test func theSummaryAppearsByItself() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let reader = ReaderModel(island: stage.model)
        stage.model.onChange = { [weak reader] in reader?.refresh() }
        func message() -> ReaderModel.Message? { if case .message(let message) = reader.content { message } else { nil } }
        func page() -> String? { if case .page(let page) = reader.content { page.text.string } else { nil } }
        stage.engines.waits = true
        try await stage.record()
        stage.recorder.stop()
        try await wait { if case .transcribing(let progress) = stage.recorder.recent.first?.stage { progress > 0 } else { false } }
        let folder = try #require(stage.sessions.first)
        reader.open(.summary, of: folder.lastPathComponent)
        try await wait { !reader.isLoading }
        #expect(message() == ReaderModel.Message(title: "There is no summary yet", detail: "Transcribing 40%"))
        #expect(!reader.canCopy && reader.silence(.me) == nil)
        (stage.engines.waits, stage.engines.summaryWaits) = (false, true)
        try await wait { message()?.detail == "Writing the summary" }
        stage.engines.summaryWaits = false
        try await wait { page()?.contains("The moon base is ready") == true }

        // The sound goes first.
        var manifest = try #require(SessionStore.manifest(in: folder))
        manifest.audioDeletedAt = Date()
        try SessionStore.write(manifest, in: folder)
        for file in RetentionPolicy.audioFiles { try FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
        reader.play(.me)
        try await wait { reader.silence(.me) == "The sound has been deleted" }
        #expect(stage.played.isEmpty && page() != nil)
        try FileManager.default.removeItem(at: folder)
        reader.reload()
        try await wait { reader.isGone && !reader.isLoading }
        #expect(message()?.title == "This recording is no longer in the folder" && !reader.canCopy)
    }

    /// The transcript can be read while the summary is still being written.
    @Test func theTranscriptComesBeforeTheSummary() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.summaryWaits = true
        try await stage.record()
        #expect(stage.model.builder.latest.isEmpty)
        stage.recorder.stop()
        try await wait { stage.model.builder.latest.first?.buttons.count == 1 }
        let name = try #require(stage.sessions.first).lastPathComponent, row = try #require(stage.model.builder.latest.first)
        #expect(row.buttons.map(\.action) == [.openTranscript(name)] && row.note == "writing the summary")
        stage.engines.summaryWaits = false
        try await wait { stage.model.builder.latest.first?.note == nil }
        #expect(stage.model.builder.latest.first?.buttons.map(\.action) == [.openSummary(name), .openTranscript(name)])
        // Beside Meeting Reporter there is no list.
        stage.oldApp(isRunning: true)
        #expect(stage.model.builder.latest.isEmpty)
    }

    /// Without a notch, or with a closed lid.
    @Test func theSignInTheMenuBar() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = NSApplication.shared
        var opened = 0
        let item = RecordingItem(model: stage.model) { opened += 1 }
        #expect(!item.isNeeded(hasNotch: false))
        try await stage.record()
        stage.now += 65
        #expect(item.isNeeded(hasNotch: false) && !item.isNeeded(hasNotch: true) && item.title(at: stage.now).string == "● 01:05")
        stage.call()
        stage.sound(zoom, seconds: 12)
        #expect(item.title(at: stage.now).string == "■ Stop recording?")
        #expect(item.makeMenu().items.map(\.title) == ["Keep recording\t⌃⌥⇧R", "Stop recording\t⌃⌥R", "Settings\t⌃⌥,"])
        stage.recorder.keepRecording()
        let menu = item.makeMenu()
        #expect(menu.items.map(\.title) == ["Stop recording\t⌃⌥R", "Settings\t⌃⌥,"])
        menu.performActionForItem(at: 1)
        menu.performActionForItem(at: 0)
        try await wait { !stage.sound.isRunning }
        #expect(opened == 1 && !item.isNeeded(hasNotch: false))
    }

    @Test func besideMeetingReporterOnlyTheRecordingGoesOn() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.waits = true
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.states.active == [.trans] }
        let first = try #require(stage.sessions.first)
        stage.now += 60
        stage.call()
        try await stage.record()

        stage.oldApp(isRunning: true)
        try await wait { stage.engines.wasStopped }
        // Meeting Reporter would take it up: it waits, and nobody works on it.
        #expect(SessionStore.status(in: first)?.state == .queued && SessionStore.status(in: first)?.runID == nil)
        #expect(stage.sound.isRunning && stage.states.active == [.rec])
        stage.recorder.stop()
        try await wait { stage.sessions.allSatisfy { SessionStore.manifest(in: $0)?.endedAt != nil } }
        #expect(!stage.signals.isOn && stage.states.active == [.idle] && stage.sessions.count == 2)
        #expect(stage.sessions.first.flatMap(SessionStore.status) == nil)
    }

    @Test func switchedOffItStopsAndKeepsWhatItHas() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        stage.model.settings.enabledParts.remove(.meet)
        try await wait { stage.manifest?.endedAt != nil }
        #expect(!stage.sound.isRunning && !stage.signals.isOn)
        stage.recorder.start()
        #expect(stage.recorder.recorderNote == .switchRecorderOn && !stage.sound.isRunning)
    }

    @Test func theHintsNoticeCallsWithoutTheRecorder() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.model.settings.enabledParts.remove(.meet)
        #expect(!stage.signals.isOn)
        stage.recorder.watchesForHints = true
        stage.call()
        #expect(stage.signals.isOn && stage.recorder.call != nil && !stage.states.active.contains(.offer))
        // Switched on in the middle of the call.
        stage.model.settings.enabledParts.insert(.meet)
        #expect(stage.states.active.contains(.offer))
        stage.model.settings.enabledParts.remove(.meet)
        #expect(stage.recorder.call != nil && !stage.states.active.contains(.offer))
        stage.recorder.watchesForHints = false
        #expect(!stage.signals.isOn && stage.recorder.call == nil)
    }

    @Test func quittingKeepsTheRecording() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        stage.now += 90
        stage.recorder.end()
        #expect(!stage.sound.isRunning && stage.manifest?.duration == 90)
    }

    /// Old sound goes only after the owner has let us do the work, unfinished recordings are closed and written down.
    @Test func theUpkeep() async throws {
        let stage = try Stage(takeOver: false)
        defer { stage.end() }
        let begun = stage.now - 50 * 86_400
        func session(_ days: Double, ended: Bool) throws -> URL {
            var manifest = RecordingManifest(startedAt: begun + days * 86_400, trigger: .manual, tracks: RetentionPolicy.audioFiles)
            if ended { manifest.endedAt = manifest.startedAt + 60 }
            let folder = try SessionStore.create(in: stage.recordings, manifest)
            for file in RetentionPolicy.audioFiles {
                let url = folder.appendingPathComponent(file)
                try Data(count: 3000).write(to: url)
                try FileManager.default.setAttributes([.modificationDate: manifest.startedAt + 60], ofItemAtPath: url.path)
            }
            return folder
        }
        let old = try session(0, ended: true), cut = try session(40, ended: false)
        SessionStore.write(TranscriptionStatus(state: .done), in: old)
        try Data("text".utf8).write(to: old.appendingPathComponent("transcript.md"))
        stage.recorder.upkeep()
        try await Task.sleep(for: .milliseconds(200))
        #expect(SessionStore.manifest(in: old)?.audioDeletedAt == nil && SessionStore.manifest(in: cut)?.endedAt == nil)

        try await stage.takeOver()
        stage.recorder.upkeep()
        try await wait { SessionStore.status(in: cut)?.state == .done }
        #expect(SessionStore.size(of: "me.m4a", in: old) == 3000)
        stage.now += 86_400
        stage.recorder.upkeep()
        try await wait { SessionStore.manifest(in: old)?.audioDeletedAt != nil }
        #expect(SessionStore.manifest(in: old)?.audioDeletedAt == stage.now && SessionStore.size(of: "me.m4a", in: old) == nil)
        #expect(SessionStore.manifest(in: cut)?.duration == 60 && SessionStore.size(of: "me.m4a", in: cut) == 3000)
    }

    @Test func aBuildWithoutWhisperStillRecords() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.missing = Set(SpeechModel.allCases)
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.recorder.recorderNote == .cannotTranscribe }
        #expect(stage.recorder.recent.map(\.stage) == [.waiting] && stage.sessions.first.flatMap(SessionStore.status) == nil)
    }

    /// The choice counts when the turn of a recording has come, and the model signs the transcript.
    @Test func theChosenModelWritesTheTranscript() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.speech = Speech(
            model: "apple-dictation", segments: [TranscriptSegment(start: 1, end: 2, text: "Thank you", speaker: .me)], language: "en"
        )
        (stage.model.settings.speechModel, stage.model.settings.speechLanguage) = (.apple, "en_US")
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.sessions.first.flatMap(SessionStore.status)?.state == .done }
        #expect(stage.engines.choices.value == [SpeechChoice(model: .apple, language: "en_US")])
        let folder = try #require(stage.sessions.first)
        let text = try String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        // Only Whisper makes up such a phrase.
        #expect(text.contains("- apple-dictation\n") && text.contains("Thank you"), "\(text)")
    }

    /// Chosen while a recording waits for its turn: it goes back and is taken up with the next model.
    @Test func aModelThatIsNotHereLetsRecordingsWait() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.missing = [.giga]
        stage.engines.waits = true
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.engines.choices.value.count == 1 }
        let first = try #require(stage.sessions.first)
        stage.now += 60
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.sessions.count == 2 && stage.sessions.allSatisfy { SessionStore.status(in: $0) != nil } }
        let second = try #require(stage.sessions.first { $0.lastPathComponent != first.lastPathComponent })
        stage.model.settings.speechModel = .giga
        stage.engines.waits = false
        try await wait { stage.recorder.recorderNote == .gigaNotReady }
        #expect(SessionStore.status(in: first)?.state == .done)
        let status = SessionStore.status(in: second)
        #expect(status?.state == .queued && status?.attempts == 0 && stage.recorder.failedTexts.isEmpty)
        #expect(stage.engines.choices.value.count == 1)
        stage.model.settings.speechModel = .apple
        #expect(stage.recorder.recorderNote == nil && stage.recorder.upkeepTimer != nil)
        stage.recorder.upkeep()
        try await wait { SessionStore.status(in: second)?.state == .done }
        #expect(stage.engines.choices.value.map(\.model) == [.whisper, .apple])
    }

    /// The model is brought when it is chosen. Without a network the recording waits and is taken up later, not lost.
    @Test func withoutANetworkRecordingsWait() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.isOffline.value = true
        stage.model.settings.speechModel = .giga
        try await wait { stage.recorder.speechFiles(of: .giga) == .failed(nil) }
        #expect(stage.engines.prepared.value == [.giga] && stage.recorder.recorderNote == nil)

        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.recorder.recorderNote == .gigaNotDownloaded }
        let folder = try #require(stage.sessions.first), status = SessionStore.status(in: folder)
        #expect(status?.state == .queued && status?.attempts == 0 && stage.recorder.failedTexts.isEmpty)
        #expect(stage.engines.choices.value.isEmpty && stage.engines.prepared.value == [.giga, .giga])

        stage.engines.isOffline.value = false
        stage.recorder.upkeep()
        try await wait { SessionStore.status(in: folder)?.state == .done }
        #expect(stage.recorder.speechFiles(of: .giga) == nil && stage.recorder.recorderNote == nil)
    }

    // MARK: - Another transcript

    /// A recording that is done, with everything that must not change.
    private func done(_ stage: Stage) async throws -> (folder: URL, id: String, files: () -> [Data?]) {
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.states.active == [.ready] }
        let folder = try #require(stage.sessions.first)
        stage.engines.speech = Speech(
            model: "apple-dictation", segments: [TranscriptSegment(start: 1, end: 2, text: "The moon bass is ready", speaker: .me)], language: "en"
        )
        return (folder, folder.lastPathComponent, {
            ["transcript.md", "summary.md", "transcription.json", "manifest.json", "me.m4a"].map { try? Data(contentsOf: folder.appendingPathComponent($0)) }
        })
    }

    @Test func anotherTranscriptStandsBesideTheFirst() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.speech.model = "whisper-large-v3-turbo-q5_0"
        let (folder, id, files) = try await done(stage), before = files(), row = stage.recorder.recent, reader = ReaderModel(island: stage.model)
        #expect(!before.contains(nil))
        stage.model.onChange = { [weak reader] in reader?.refresh() }
        func page() -> String { if case .page(let page) = reader.content { page.text.string } else { "" } }
        reader.open(.transcript, of: id)
        try await wait { !reader.isLoading }
        #expect(reader.versions.map(\.title) == ["First transcript: Whisper"] && reader.gap == nil && reader.wish == nil)

        stage.engines.waits = true
        reader.transcribeAgain(with: .apple)
        try await wait { reader.wishText == "Apple: transcribing 50%" }
        // For the list the recording is as good as before, and the text is not there before it is whole.
        #expect(stage.recorder.recent == row && files() == before && reader.versions.count == 1)
        let content = stage.model.builder.content(of: .trans)
        #expect(stage.states.active == [.trans, .ready] && content.text == "50%" && content.progress == 0.5)
        #expect(content.title == "Transcribing again: Apple" && content.detail == Phrase.callWithoutAnEvent(.en))
        #expect(stage.recorder.isAwake)
        stage.engines.waits = false
        try await wait { reader.versions.map(\.title) == ["First transcript: Whisper", "Apple"] && !reader.isLoading }
        #expect(reader.wish == nil && SessionStore.request(in: folder) == nil && page().contains("moon base") && !stage.recorder.isAwake)
        reader.choose(.apple)
        #expect(page().contains("moon bass") && stage.recorder.recent == row && files() == before)
        reader.openFolder()
        #expect(stage.revealed.map(\.lastPathComponent) == ["transcript.apple.md"])
    }

    /// One after another: the recording itself first, then its other transcript, and a click leads to that one.
    @Test func theNotchTellsAboutBoth() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let (_, id, _) = try await done(stage)
        var repeated = 0, read: [String?] = []
        stage.model.onRepeated = { if $0 == .ready { repeated += 1 } }
        stage.model.onRead = { read = [$0.rawValue, $1, $2?.rawValue] }
        func title() -> String { stage.model.builder.content(of: .ready).title }
        #expect(stage.recorder.transcribeAgain(id, with: .apple))
        #expect(stage.states.active.contains(.trans))
        try await wait { !stage.states.active.contains(.trans) }
        #expect(stage.states.active == [.ready] && title() == "Summary ready" && repeated == 0)
        stage.model.perform(.later)
        #expect(stage.states.active == [.ready] && title() == "New transcript ready: Apple" && repeated == 1)

        // A new meeting comes in front of it.
        stage.now += 60
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.states.active == [.ready] && title() == "Summary ready" }
        #expect(repeated == 2)
        stage.recorder.putSummaryOff()
        stage.model.perform(try #require(stage.model.builder.content(of: .ready).buttons.first).action)
        #expect(read == ["transcript", id, "apple"] && stage.states.active == [.idle])

        let reader = ReaderModel(island: stage.model)
        reader.open(.transcript, of: id, by: .apple)
        try await wait { !reader.isLoading }
        if case .page(let page) = reader.content { #expect(page.text.string.contains("moon bass")) } else { Issue.record("no text") }
    }

    /// Broken, silent, stopped by the owner or cut off by the end of the app: the texts are the same as before.
    @Test(arguments: ["fails", "silent", "stopped", "quit"]) func whatComesToNothingChangesNothing(how: String) async throws {
        let stage = try Stage()
        defer { stage.end() }
        let (folder, id, files) = try await done(stage), before = files(), own = folder.appendingPathComponent("transcript.apple.md")
        try Data("an earlier one".utf8).write(to: own)
        (stage.engines.waits, stage.engines.fails) = (true, how == "fails")
        if how == "silent" { stage.engines.speech.segments = [] }
        #expect(stage.recorder.transcribeAgain(id, with: .apple))
        try await wait { stage.recorder.another(of: id)?.stage == .transcribing(50) }
        stage.recorder.putSummaryOff()
        #expect(stage.states.active == [.trans])
        #expect(SessionStore.request(in: folder) == AnotherRequest(model: .apple))
        switch how {
        case "stopped": stage.recorder.forgetAnother(id)
        case "quit": stage.recorder.end()
        default: stage.engines.waits = false
        }
        try await wait { stage.recorder.another(of: id)?.isActive != true }
        if ["stopped", "quit"].contains(how) { try await wait { stage.engines.wasStopped } }
        #expect(files() == before && (try? String(contentsOf: own, encoding: .utf8)) == "an earlier one")
        #expect(stage.recorder.recent.first?.stage == .ready && stage.recorder.failedTexts.isEmpty)
        // The notch is quiet again. Only what has failed by itself is heard and stands beside the recording.
        let hasFailed = ["fails", "silent"].contains(how), line = stage.model.builder.latest.first
        #expect(stage.states.active == [.idle] && stage.recorder.failedAgain == (hasFailed ? [id] : []))
        #expect(line?.hasFailed == hasFailed && line?.note == (hasFailed ? "Apple: failed" : nil))
        #expect(line?.buttons.map(\.action) == [.openSummary(id), .openTranscript(id)])

        // The window says what has not been done, also after another start, until the owner has read it.
        let reader = ReaderModel(island: stage.model)
        reader.open(.transcript, of: id)
        try await wait { !reader.isLoading }
        let request = SessionStore.request(in: folder)
        switch how {
        case "stopped": #expect(request == nil && reader.wish == nil)
        case "quit": #expect(request == AnotherRequest(model: .apple) && reader.wishText == "The transcript by Apple was not finished.")
        case "silent": #expect(request?.error == "No speech was found" && reader.wishText?.hasSuffix("No speech was found") == true)
        default: #expect(request?.error != nil && reader.wish?.isActive == false)
        }
        reader.forgetAnother()
        #expect(SessionStore.request(in: folder) == nil && reader.wish == nil)
    }

    @Test func anotherTranscriptNeedsAllOfTheSound() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let (folder, id, _) = try await done(stage), reader = ReaderModel(island: stage.model)
        stage.model.onChange = { [weak reader] in reader?.refresh() }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("others.m4a"))
        reader.open(.transcript, of: id)
        try await wait { !reader.isLoading }
        #expect(reader.gap?.hasPrefix("Only one side of the sound is left") == true)
        // Asked for all the same, as when the file goes while the window is open.
        reader.transcribeAgain(with: .apple)
        try await wait { reader.another?.isActive == false }
        #expect(stage.engines.choices.value.count == 1)
        var manifest = try #require(SessionStore.manifest(in: folder))
        manifest.audioDeletedAt = Date()
        try SessionStore.write(manifest, in: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("me.m4a"))
        reader.reload()
        try await wait { reader.gap?.hasPrefix("The sound has been deleted") == true }
        // Said once: above the transcript, or below the summary.
        #expect(reader.silence == nil)
        reader.show(.summary)
        #expect(reader.silence == "The sound has been deleted")
    }

    /// Also when the other transcript has begun already: it begins anew afterwards.
    @Test func aNewMeetingComesFirst() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let (folder, id, files) = try await done(stage), before = files()
        stage.engines.waits = true
        #expect(stage.recorder.transcribeAgain(id, with: .apple))
        try await wait { stage.engines.choices.value.count == 2 }
        stage.now += 60
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.engines.choices.value.count == 3 }
        #expect(stage.engines.choices.value.map(\.model) == [.whisper, .apple, .whisper])
        #expect(stage.recorder.another(of: id)?.stage == .waiting)
        stage.engines.waits = false
        try await wait { SessionStore.hasText("transcript.apple.md", in: folder) }
        #expect(stage.engines.choices.value.map(\.model) == [.whisper, .apple, .whisper, .apple] && files() == before)
        #expect(stage.recorder.recent.map(\.stage) == [.ready, .ready])
    }

    /// The system may not stop a download when it is told to.
    @Test func whatDoesNotStopIsNotWaitedFor() async throws {
        let isOver = Shared(false), hasBegun = Shared(false)
        let task = Task {
            try await Background.whileWanted {
                hasBegun.value = true
                while !isOver.value { try? await Task.sleep(for: .milliseconds(2)) }
            }
        }
        try await wait { hasBegun.value }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        isOver.value = true
    }

    // MARK: - The system

    /// The server is not left behind when the app is gone: then the pipe ends.
    @Test func theServerEndsWithTheApp() async throws {
        let server = Process(), lifeline = Pipe(), binary = "/usr/bin/yes"
        server.executableURL = URL(fileURLWithPath: "/bin/sh")
        server.arguments = ["-c", LlamaServer.script, binary]
        server.standardInput = lifeline
        server.standardOutput = FileHandle.nullDevice
        try server.run()
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.isRunning)
        try lifeline.fileHandleForWriting.close()
        try await wait { !server.isRunning }
        #expect(server.terminationReason == .uncaughtSignal)

        let ours = try LlamaServer(binary: URL(fileURLWithPath: binary), arguments: []), pid = ours.processIdentifier
        #expect(kill(pid, 0) == 0)
        ours.end()
        try await wait { kill(pid, 0) != 0 }
        // One that quits at once is not waited for.
        let broken = try LlamaServer(binary: URL(fileURLWithPath: "/usr/bin/false"), arguments: [])
        await #expect(throws: LlamaServer.Problem.self) { try await broken.waitUntilReady(seconds: 20) }
    }

    /// The real list of the sound system. What is in it depends on the Mac.
    @Test func theSoundSystemAnswers() async throws {
        let signals = CallSignals()
        var answers = 0
        signals.onSnapshot = { _ in answers += 1 }
        signals.start()
        try await wait { answers == 1 }
        signals.look()
        try await wait { answers >= 2 }
        signals.stop()
        signals.look()
        let before = answers
        try await Task.sleep(for: .milliseconds(300))
        #expect(answers == before)
    }
}

/// Not on the main thread: all of this takes a while, and the hooks of Claude in the other tests wait only for a moment.
@Suite(.serialized)
struct SoundFileTests {
    private func tone(_ rate: Double, _ channels: AVAudioChannelCount, seconds: Double) throws -> AVAudioPCMBuffer {
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)))
        buffer.frameLength = buffer.frameCapacity
        // Only the last channel says anything.
        for frame in 0..<Int(buffer.frameLength) {
            for channel in 0..<Int(channels) {
                buffer.floatChannelData?[channel][frame] = channel == Int(channels) - 1 ? sinf(Float(Double(frame) / rate * 2 * .pi * 440)) * 0.5 : 0
            }
        }
        return buffer
    }

    /// Headsets come with 16 kHz, studio devices with many channels.
    @Test(arguments: [(8000.0, 1), (16_000, 1), (44_100, 1), (48_000, 2), (96_000, 4), (192_000, 1)])
    func everyMicrophoneFits(rate: Double, channels: Int) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000)
        for second in 1...3 { writer.append(try tone(rate, AVAudioChannelCount(channels), seconds: 1), end: Double(second)) }
        writer.finish()
        let samples = try AudioLoader.samples(url)
        #expect(abs(Double(samples.count) / 16_000 - 3) < 0.15, "\(samples.count)")
        #expect((samples.map(abs).max() ?? 0) > 0.3 / Float(channels))
    }

    /// Both channels of a loud voice together must not be cut.
    @Test func aStereoMicrophoneIsNotDistorted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000), sound = try tone(48_000, 2, seconds: 1)
        for frame in 0..<Int(sound.frameLength) {
            let value = (sound.floatChannelData?[1][frame] ?? 0) * 1.8
            for channel in 0...1 { sound.floatChannelData?[channel][frame] = value }
        }
        writer.append(sound, end: 1)
        writer.finish()
        let samples = try AudioLoader.samples(url)[4000..<12_000], power = samples.reduce(0) { $0 + $1 * $1 } / 8000
        // A sine of 0.9. Cut off at 1 the sum would have a power of 0.8.
        #expect(abs(power - 0.405) < 0.04, "\(power)")
    }

    /// As when the microphone was away, or the Mac was silent. The end of the sound must not be lost either.
    @Test func aPauseOfTwoHours() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a"), failures = Shared(0)
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000) { _ in failures.value += 1 }
        writer.append(try tone(48_000, 1, seconds: 1), end: 1)
        writer.append(try tone(48_000, 1, seconds: 1), end: 7202)
        writer.finish()
        #expect(failures.value == 0)
        // Only the end: all of it would take a gigabyte.
        let file = try AVAudioFile(forReading: url), rate = file.processingFormat.sampleRate, end = Int64(7202 * rate)
        #expect(abs(Double(file.length - end)) < 0.2 * rate)
        for (second, isLoud) in [(3600, false), (7200, false), (7201, true)] {
            file.framePosition = Int64(Double(second) * rate) + 5000
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 30_000))
            try file.read(into: buffer, frameCount: 30_000)
            let data = try #require(buffer.floatChannelData?[0]), peak = (0..<Int(buffer.frameLength)).map { abs(data[$0]) }.max() ?? 0
            #expect(isLoud ? peak > 0.3 : peak < 0.01, "\(second): \(peak)")
        }
    }

    /// The other track goes on, and this one too as soon as it can be understood again.
    @Test func anUnknownFormatDoesNotEndTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a"), troubles = Shared<[TrackWriter.Trouble]>([])
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000) { trouble in troubles.value += [trouble] }
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 10_000_000, channels: 1, interleaved: false))
        let odd = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1000))
        odd.frameLength = 1000
        for piece in 1...12 { writer.append(odd, end: Double(piece) / 10) }
        #expect(troubles.value == [.notUnderstood])
        writer.append(try tone(48_000, 1, seconds: 1), end: 3)
        writer.finish()
        #expect(troubles.value == [.notUnderstood, .understoodAgain])
        #expect(abs(Double(try AudioLoader.samples(url).count) / 16_000 - 3) < 0.2)
    }

    @Test func aStreamThatDoesNotStopIsNotWaitedFor() async {
        let begun = Date()
        let isDone = await SystemTrack.wait(atMost: 0.2) { try? await Task.sleep(for: .seconds(20)) }
        #expect(!isDone && Date().timeIntervalSince(begun) < 5)
    }

    /// Another microphone in the middle and a pause before it: the time stays right.
    @Test func aPauseBecomesSilence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000)
        writer.append(try tone(48_000, 1, seconds: 1), end: 1)
        writer.append(try tone(24_000, 1, seconds: 1), end: 5)
        writer.finish()
        let samples = try AudioLoader.samples(url)
        #expect(abs(Double(samples.count) / 16_000 - 5) < 0.15)
        #expect((samples[24_000..<56_000].map(abs).max() ?? 1) < 0.01 && (samples[66_000..<78_000].map(abs).max() ?? 0) > 0.3)
    }

    /// As a crash would leave it.
    @Test func anUnfinishedTrackCanBeRead() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a"), copy = url.appendingPathExtension("m4a")
        defer { [url, copy].forEach { try? FileManager.default.removeItem(at: $0) } }
        let writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000)
        for second in 1...20 {
            writer.append(try tone(48_000, 1, seconds: 1), end: Double(second))
            try await Task.sleep(for: .milliseconds(20))
        }
        var seconds = 0.0
        for _ in 0..<100 where seconds < 9 {
            try await Task.sleep(for: .milliseconds(20))
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: url, to: copy)
            seconds = Double((try? AudioLoader.samples(copy).count) ?? 0) / 16_000
        }
        #expect(seconds >= 9)
        writer.finish()
    }

    /// Whoever listens on the port has to know the key before anything of a conversation goes there.
    @Test func onlyOurOwnServerIsTalkedTo() async throws {
        func server(_ allowed: String) throws -> LlamaServer {
            let code = """
            use IO::Socket::INET; my %a = @ARGV;
            my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => $a{"--port"}, Listen => 5, ReuseAddr => 1) or exit 1;
            while (my $c = $s->accept) {
                my ($path, $key) = ("", "");
                while (my $l = <$c>) { $path = $1 if $l =~ m{^GET (\\S+)}; $key = $1 if $l =~ /^Authorization: Bearer (\\S+)/i; last if $l =~ /^\\r?$/; }
                my $ok = $path eq "/health" || \(allowed);
                print $c "HTTP/1.1 " . ($ok ? "200 OK" : "401 No") . "\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\n{}";
                close $c;
            }
            """
            return try LlamaServer(binary: URL(fileURLWithPath: "/usr/bin/perl"), arguments: ["-e", code, "--"])
        }
        let ours = try await LlamaServer.ready(seconds: 20) { try server("$key eq $ENV{LLAMA_API_KEY}") }
        ours.end()
        for stranger in ["1", "0"] {
            var tries = 0
            await #expect(throws: LlamaServer.Problem.stranger) {
                _ = try await LlamaServer.ready(seconds: 20) {
                    tries += 1
                    return try server(stranger)
                }
            }
            #expect(tries == 3)
        }
    }

    @Test func aServerThatDoesNotStartIsTriedAgain() async throws {
        var tries = 0
        await #expect(throws: LlamaServer.Problem.self) {
            _ = try await LlamaServer.ready(seconds: 20) {
                tries += 1
                return try LlamaServer(binary: URL(fileURLWithPath: "/usr/bin/false"), arguments: [])
            }
        }
        #expect(tries == 3)
    }
}

@Test func onlyHeadphonesKeepTheOthersOutOfTheRoom() {
    let builtIn = kAudioDeviceTransportTypeBuiltIn, headphones: UInt32 = 0x6864706e, speakers: UInt32 = 0x6973706b
    #expect(SoundOutput.isHeadphones(transport: builtIn, source: headphones))
    #expect(!SoundOutput.isHeadphones(transport: builtIn, source: speakers) && !SoundOutput.isHeadphones(transport: builtIn, source: nil))
    for transport in [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeUSB] { #expect(SoundOutput.isHeadphones(transport: transport, source: nil)) }
    for transport in [nil, kAudioDeviceTransportTypeHDMI] { #expect(!SoundOutput.isHeadphones(transport: transport, source: nil)) }
}
