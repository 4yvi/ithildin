import CalendarCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import Synchronization
import Testing
@testable import Ithildin

@MainActor
private final class FakeRecorder: HintRecording {
    var running: OngoingCall?, call: OngoingCall?, recordingFolder: URL?, recordingSince: Date?
    let usualFolder = "/moon/recordings", tap = SoundTap()
    var isListening = true, watchesForHints = false
    /// A call may be about to begin, and an ended recording may still hold the sound.
    var mayBeOnCall = false, isClosing = false
    var isOnCall: Bool { mayBeOnCall || call != nil || running != nil }
    func soundClosed() async { while isClosing { try? await Task.sleep(for: .milliseconds(2)) } }
    func liveSpeech(progress: (Int) -> Void) async throws -> LiveSpeech.Launch {
        LiveSpeech.Launch(program: URL(fileURLWithPath: "/moon/speech"), files: [:], isBeside: false)
    }
}

@MainActor
private final class FakeSpeech: HintSpeech {
    var onEvent: (LiveSpeech.Event) -> Void = { _ in }
    var launch: @MainActor () async throws -> LiveSpeech.Launch = { throw SpeechProblem.notHere }
    let feed = LiveFeed()
    private(set) var isOn = false
    func start() { isOn = true }
    func stop() { isOn = false }
    func stopNow() { isOn = false }
    func flush(_ voice: Voice) { onEvent(.quiet(voice)) }
    func reset(_ voice: Voice) { onEvent(.quiet(voice)) }
    func refresh() {}

    func say(_ text: String, _ voice: Voice = .them) { onEvent(.phrase(HeardPhrase(voice: voice, start: feed.now - 1, end: feed.now, text: text))) }
}

private final class FakeEar: HintEar {
    private let open = Mutex(false)
    var isOpen: Bool { open.withLock { $0 } }
    func start() { open.withLock { $0 = true } }
    func stop() async {
        try? await Task.sleep(for: .milliseconds(100))
        open.withLock { $0 = false }
    }
}

@MainActor
private final class Stage {
    let folder: URL, claude: FakeClaude, recorder = FakeRecorder(), speech = FakeSpeech(), call = FakeEar(), microphone = FakeEar(), time = Shared(Date())
    let service: HintService

    init() throws {
        folder = try temporaryFolder()
        let notes = folder.appendingPathComponent("notes"), folder = folder
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try Data("# Dome\nThe glass of the dome arrives on Friday".utf8).write(to: notes.appendingPathComponent("dome.md"))
        claude = try FakeClaude(answer: #"""
        case "$line" in *utterance*) say '{\"q\":true,\"question\":\"When does the glass arrive?\",\"terms\":[\"glass\"],\"kind\":\"notes\"}';; *) say 'L: On Friday\nS: 1';; esac
        """#)
        let binary = claude.binary, speech = speech, call = call, microphone = microphone, time = time
        let world = HintWorld(
            now: { time.value }, claude: { binary },
            projects: { ProjectList(home: homeFolder(folder.appendingPathComponent("home")), environment: [:], userHome: folder, recordings: $0) },
            speech: { launch in
                speech.launch = launch
                return speech
            }, call: { _, _ in call }, microphone: { _, _ in microphone }
        )
        var settings = Settings()
        (settings.hints.mode, settings.hints.mainFolder, settings.hints.knowsProjects) = (.work, notes.path, false)
        service = HintService(world: world, recorder: recorder, settings: settings)
    }

    func record() throws {
        let recording = folder.appendingPathComponent("recording")
        try FileManager.default.createDirectory(at: recording, withIntermediateDirectories: true)
        (recorder.running, recorder.recordingFolder, recorder.recordingSince) = (OngoingCall(since: time.value, eventID: nil), recording, time.value)
        service.recorderChanged()
    }

    func end() async throws {
        service.stop()
        let ours = Set(claude.lines("starts").compactMap { Int32($0) })
        try await until { ClaudeProcess.running.isDisjoint(with: ours) }
        #expect(ours.allSatisfy { kill($0, 0) != 0 })
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.removeItem(at: claude.folder)
    }
}

@MainActor
struct HintServiceTests {
    @Test(.timeLimit(.minutes(1))) func aQuestionOfTheOthersGetsACardAndAPlaceInTheFile() async throws {
        let stage = try Stage(), service = stage.service
        try stage.record()
        service.setOn(true)
        #expect(stage.speech.isOn && !stage.call.isOpen && !stage.microphone.isOpen)
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards[0].body.lead == "On Friday" && service.cards[0].body.source.contains("dome.md") && !service.cards[0].isOwn)
        let file = stage.folder.appendingPathComponent("recording/hints.md")
        try await until { (try? String(contentsOf: file, encoding: .utf8))?.contains("On Friday") == true }
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["hints.md"])
        // Without its ears nothing happens to the recording, and the owner can still type.
        stage.speech.onEvent(.failed("broken"))
        #expect(service.hints.trouble == .speechIsBroken && service.hints.phase == .meeting(isRecorded: true) && stage.recorder.running != nil)
        // The next try has begun, but it may fail like the last one.
        _ = try await stage.speech.launch()
        #expect(service.hints.trouble == .speechIsBroken)
        stage.speech.onEvent(.ready)
        #expect(service.hints.trouble == nil)
        try await stage.end()
    }

    /// Nobody says anything after it, so nothing but its own time brings it on.
    @Test(.timeLimit(.minutes(1))) func aQuestionOfTheOwnerInARecordingIsAnsweredToo() async throws {
        let stage = try Stage(), service = stage.service
        service.setOn(true)
        // Without a recording his side is not listened to.
        stage.speech.say("When does the glass arrive?", .me)
        try stage.record()
        stage.speech.say("So when does the glass arrive?", .me)
        try await until { service.cards.first?.status == .done }
        #expect(service.cards.count == 1 && service.cards[0].isOwn && stage.claude.lines("heard").count == 2)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func theEarsCloseWithTheMeetingAndBeforeARecording() async throws {
        let stage = try Stage(), service = stage.service
        // Switched on in the first seconds of the call: nobody is sure of it yet, but it belongs to it.
        stage.recorder.mayBeOnCall = true
        service.setOn(true)
        (stage.recorder.mayBeOnCall, stage.recorder.call) = (false, OngoingCall(since: stage.time.value, eventID: nil))
        service.recorderChanged()
        try await until { stage.call.isOpen }
        #expect(!stage.microphone.isOpen)
        // A recording begins in the middle.
        try stage.record()
        await service.beforeRecording()
        #expect(!stage.call.isOpen)
        // It ends, and the call goes on. Our own ear waits until the sound is free.
        (stage.recorder.running, stage.recorder.recordingFolder, stage.recorder.recordingSince) = (nil, nil, nil)
        stage.recorder.isClosing = true
        service.recorderChanged()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!stage.call.isOpen)
        stage.recorder.isClosing = false
        service.toggleMicrophone()
        try await until { stage.call.isOpen && stage.microphone.isOpen }
        #expect(service.states.keys.contains(.hear))
        // The meeting is over, and nobody comes back.
        stage.recorder.call = nil
        service.recorderChanged()
        #expect(service.hints.phase != .off)
        stage.time.value += 11
        service.recorderChanged()
        #expect(service.hints.phase == .off && service.states.isEmpty && !stage.speech.isOn && !stage.recorder.watchesForHints)
        try await until { !stage.call.isOpen && !stage.microphone.isOpen }
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func anOldAnswerDoesNotMeetANewCard() async throws {
        let stage = try Stage(), service = stage.service
        service.ask("When does the glass arrive?")
        // The numbers of the cards begin again.
        service.settings.enabledParts.remove(.hint)
        #expect(service.cards.isEmpty && service.hints.phase == .off)
        service.settings.enabledParts.insert(.hint)
        service.ask("Which glass is on its way?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards.map(\.question) == ["Which glass is on its way?"])
        try await stage.end()
    }

    @Test func theReplayKnowsWhatToPlay() throws {
        let options = try HintsReplayOptions([
            "--hints-replay", "a.wav", "--me", "b.wav", "--from", "01:30", "--to", "2:00", "--hint-mode", "work", "--folders", "/moon,/mars", "--no-claude"
        ])
        #expect(options.others == "a.wav" && options.me == "b.wav" && options.from == 90 && options.to == 120)
        #expect(options.mode == .work && options.folders == ["/moon", "/mars"] && !options.usesClaude)
        for wrong in [["--hints-replay"], ["--hints-replay", "a", "--from", "90"], ["--hints-replay", "a", "--from", "2:00", "--to", "1:00"], ["--hints-replay", "a", "--demo"]] {
            #expect(throws: LaunchOptions.Problem.self) { try HintsReplayOptions(wrong) }
        }
    }
}
