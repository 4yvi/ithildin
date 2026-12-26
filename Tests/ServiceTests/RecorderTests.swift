import AVFoundation
import CalendarCore
import Foundation
import IthildinKit
import NotchCore
import RecorderCore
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
    var fails = false, isRunning = false

    func start(in folder: URL) async throws {
        for file in RetentionPolicy.audioFiles { try Data(count: 5000).write(to: folder.appendingPathComponent(file)) }
        if fails { throw NoMicrophone() }
        isRunning = true
    }

    func stop() async { isRunning = false }
    func stopNow() { isRunning = false }
}

/// Hears what it is told, or waits to be let go.
private final class FakeEngines: TextEngines, @unchecked Sendable {
    var canTranscribe = true, waits = false
    var speech = Speech(segments: [TranscriptSegment(start: 1, end: 2, text: "The moon base is ready", speaker: .me)], language: "en")
    var wasStopped = false

    func transcribe(_ folder: URL, tracks: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> Speech {
        progress(.transcribing, 50)
        while waits {
            do { try await Task.sleep(for: .milliseconds(5)) } catch {
                wasStopped = true
                throw error
            }
        }
        return speech
    }

    func summarize(_ lines: [String], progress: @escaping @Sendable (TranscriptionState, Int) -> Void) async throws -> String { "## " + lines.joined() }
    func settle() {}
}

private final class FakeCalendar: MeetingLookup {
    var meeting: CurrentMeeting?
    func currentMeeting(at date: Date) -> CurrentMeeting? { meeting }
}

/// The recorder with the notch behind it. Everything it touches is in a temporary folder.
@MainActor
private final class Stage {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ith-rec-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let signals = FakeSignals(), sound = FakeSound(), engines = FakeEngines(), calendar = FakeCalendar()
    var now = Date(timeIntervalSince1970: 1_790_000_000)
    var isOldRunning = false, access = AccessState.granted, asked = 0, opened: [URL] = []
    private(set) var recorder: RecorderService!
    private(set) var model: IslandModel!
    var states: LiveStates!

    init(takeOver: Bool = true, hasPredecessor: Bool = true) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let access = SoundAccess(state: { [unowned self] in self.access }, ask: { [unowned self] done in
            asked += 1
            done()
        })
        let world = RecorderWorld(
            memory: ServiceMemory(home: HomeFolder(environment: ["ITHILDIN_HOME": home.path], applicationSupport: home)), usualFolder: home.appendingPathComponent("Recordings"), onlyInside: home,
            signals: signals, makeSound: { [sound] in sound }, access: access, engines: engines,
            hasPredecessor: { hasPredecessor }, isOldAppRunning: { [unowned self] in isOldRunning },
            now: { [unowned self] in now }, open: { [unowned self] in opened.append($0) }
        )
        recorder = RecorderService(world: world, settings: Settings())
        recorder.meetings = calendar
        states = LiveStates(sources: [LiveStates.Source(states: { [unowned self] in recorder.states }, expire: { [unowned self] in if $0 == .ready { recorder.putSummaryOff() } })])
        var services = NoServices.make()
        (services.states, services.recorder) = (states, recorder)
        model = IslandModel(services: services)
        model.onSettings = { [unowned self] in recorder.settings = $0 }
        recorder.begin()
        if takeOver { recorder.takeOverRecording() }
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
    func sound(_ app: String?, usesInput: Bool = false, seconds: Double) {
        signals.now = AudioSnapshot(processes: app.map { [AudioProcess(bundleID: $0, usesInput: usesInput)] } ?? [], runningApps: Set(app.map { [$0] } ?? []))
        let end = now + seconds
        signals.look()
        while now < end {
            now += 1
            signals.look()
        }
    }

    func call(_ app: String = zoom, seconds: Double = 5) { sound(app, usesInput: true, seconds: seconds) }

    func record() async throws {
        recorder.start()
        try await wait { self.sound.isRunning && self.states.active.contains(.rec) }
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
        stage.recorder.takeOverRecording()
        #expect(!stage.signals.isOn && stage.recorder.recorderTakeover?.isRunning == true)
        stage.oldApp(isRunning: false)
        #expect(!stage.signals.isOn)
        stage.recorder.takeOverRecording()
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

    @Test func theOldSettingsComeAlongOnce() throws {
        let name = "ithildin-test-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name)), domain = name + ".old"
        defer { [name, domain].forEach(defaults.removePersistentDomain) }
        let usual = HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere")), memory = ServiceMemory(home: usual, defaults: defaults)
        let old = RecorderSettings(recordingsFolder: URL(fileURLWithPath: "/x/meetings"), suggestOnCall: false, retentionDays: 90, summarize: false)
        defaults.setPersistentDomain(["settings.v1": try JSONEncoder().encode(old)], forName: domain)
        let new = try #require(memory.migratedRecorder(Settings(), domain: domain))
        #expect(!new.offersToRecord && !new.writesSummary && new.keepAudioDays == 90 && new.recordingsFolder == "/x/meetings")
        #expect(memory.migratedRecorder(Settings(), domain: domain) == nil && !memory.has(.meetingReporterWasUnreadable))
    }

    @Test func unreadableSettingsDeleteNothing() throws {
        let name = "ithildin-test-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name)), domain = name + ".old"
        defer { [name, domain].forEach(defaults.removePersistentDomain) }
        let memory = ServiceMemory(home: HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere")), defaults: defaults)
        defaults.setPersistentDomain(["settings.v1": "?"], forName: domain)
        #expect(memory.migratedRecorder(Settings(), domain: domain)?.keepAudioDays == 0 && memory.has(.meetingReporterWasUnreadable))
        // A home of its own never looks.
        let debug = ServiceMemory(home: HomeFolder(environment: ["ITHILDIN_HOME": "/nowhere/x"], applicationSupport: URL(fileURLWithPath: "/nowhere")), defaults: defaults)
        #expect(debug.migratedRecorder(Settings(), domain: domain) == nil)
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
        stage.model.perform(try #require(content.buttons.first).action)
        #expect(stage.opened.map(\.lastPathComponent) == ["summary.md"] && !stage.states.active.contains(.ready))
        // The call is still on, but it is not offered again.
        #expect(stage.states.active == [.call])
    }

    @Test func aMutedMicrophoneDoesNotStopTheRecording() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 9)
        #expect(stage.states.active == [.rec])
        stage.sound(zoom, seconds: 5)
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

    @Test(arguments: [true, false]) func theEndOfTheProgramStopsAfterAMinute(asks: Bool) async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.model.settings.asksWhenCallEnds = asks
        stage.call()
        try await stage.record()
        stage.sound(zoom, seconds: 30)
        #expect(stage.states.active == [asks ? .stop : .rec])
        stage.sound(nil, seconds: 58)
        #expect(stage.sound.isRunning)
        stage.sound(nil, seconds: 3)
        try await wait { !stage.sound.isRunning && stage.manifest?.endedAt != nil }
        #expect(!stage.states.active.contains(.rec) && !stage.states.active.contains(.stop))
    }

    @Test func theOwnerHasTheLastWord() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        try await stage.record()
        stage.sound(nil, seconds: 12)
        #expect(stage.states.active == [.stop])
        stage.model.perform(.keepRecording)
        stage.sound(nil, seconds: 3600)
        #expect(stage.states.active == [.rec] && stage.sound.isRunning)
    }

    /// Something that is not a call may be recorded too, a call in between does not end it.
    @Test func aRecordingWithoutACallNeverStopsByItself() async throws {
        let stage = try Stage()
        defer { stage.end() }
        try await stage.record()
        #expect(stage.manifest?.trigger == .manual && stage.manifest?.appName == nil)
        stage.call()
        #expect(stage.states.active == [.rec] && stage.manifest?.appName == "Zoom")
        stage.sound(nil, seconds: 3600)
        #expect(stage.sound.isRunning && stage.states.active == [.stop])
    }

    @Test func aDeclinedCallIsNotOfferedAgain() throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.call()
        stage.model.perform(.notNow)
        #expect(stage.states.active == [.call])
        stage.sound(zoom, seconds: 30)
        #expect(stage.states.active == [.idle])
        stage.call()
        #expect(stage.states.active == [.call])
        // Another meeting of the calendar in the same program.
        stage.sound(zoom, seconds: 30)
        stage.calendar.meeting = CurrentMeeting(id: "8", title: "Next one")
        stage.call()
        #expect(stage.states.active == [.offer])
        stage.model.perform(.notNow)
        // A long time later it is a new call.
        stage.sound(zoom, seconds: 400)
        stage.call()
        #expect(stage.states.active == [.offer])
        // The setting is switched off under the eyes.
        stage.model.settings.offersToRecord = false
        #expect(stage.states.active == [.call])
    }

    // MARK: - Trouble

    @Test func withoutPermissionOrMicrophoneNothingIsLeft() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.access = .denied
        stage.recorder.start()
        #expect(stage.asked == 1 && stage.sessions.isEmpty && stage.recorder.recorderNote == .recorderNeedsAccess)
        stage.access = .granted
        stage.sound.fails = true
        stage.recorder.start()
        try await wait { stage.recorder.recorderNote == .cannotRecord }
        #expect(stage.sessions.isEmpty && stage.states.active == [.idle])
        stage.sound.fails = false
        try await stage.record()
        #expect(stage.recorder.recorderNote == nil)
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

        stage.recorder.takeOverRecording()
        stage.recorder.upkeep()
        try await wait { SessionStore.status(in: cut)?.state == .done }
        #expect(SessionStore.manifest(in: old)?.audioDeletedAt == stage.now && SessionStore.size(of: "me.m4a", in: old) == nil)
        #expect(SessionStore.manifest(in: cut)?.duration == 60 && SessionStore.size(of: "me.m4a", in: cut) == 3000)
    }

    @Test func aBuildWithoutWhisperStillRecords() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.engines.canTranscribe = false
        try await stage.record()
        stage.recorder.stop()
        try await wait { stage.recorder.recorderNote == .cannotTranscribe }
        #expect(stage.recorder.recent.map(\.stage) == [.waiting] && stage.sessions.first.flatMap(SessionStore.status) == nil)
    }

    // MARK: - Files and helpers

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
        #expect((samples.map(abs).max() ?? 0) > 0.3)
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
