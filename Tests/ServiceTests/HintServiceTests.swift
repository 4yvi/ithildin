import CalendarCore
import CoreAudio
import Foundation
import HintCore
import IthildinKit
import NotchCore
import SpeechCore
import Synchronization
import Testing
@testable import Ithildin

@MainActor
private final class FakeRecorder: HintRecording {
    var running: OngoingCall?, call: OngoingCall?, recordingFolder: URL?, recordingSince: Date?
    let usualFolder = "/moon/recordings", tap = SoundTap()
    var isListening = true, watchesForHints = false, hintsWantMicrophone = false
    var othersUseMicrophone: Bool? = false, callUsesMicrophone = false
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

    func say(_ text: String, _ voice: Voice = .them, lasting: Double = 1) { onEvent(.phrase(HeardPhrase(voice: voice, start: feed.now - lasting, end: feed.now, text: text))) }
    /// It sounds like a question already.
    func begin(_ text: String) { onEvent(.draft(HeardPhrase(voice: .them, start: feed.now - 3, end: feed.now, text: text, asked: feed.now))) }
    func takeBack() { onEvent(.mark(QuickSignal(kind: .dropped, at: feed.now, heard: feed.now))) }
}

private final class FakeEar: HintEar {
    private let open = Mutex(false)
    let onEvent = Mutex<@Sendable (HintEarEvent) -> Void>({ _ in })
    let usesHeadphones = Mutex(false)
    var isOpen: Bool { open.withLock { $0 } }
    func start() { open.withLock { $0 = true } }
    func start(withHeadphones: Bool) {
        usesHeadphones.withLock { $0 = withHeadphones }
        start()
    }
    func stop() async {
        try? await Task.sleep(for: .milliseconds(100))
        open.withLock { $0 = false }
    }
}

@MainActor
private final class Stage {
    let folder: URL, claude: FakeClaude, recorder = FakeRecorder(), speech = FakeSpeech(), call = FakeEar(), microphone = FakeEar(), room = FakeEar(), time = Shared(Date())
    let service: HintService

    /// `direct`: what a script does with a message that asks for both at once. Without it, it does not keep to the form.
    init(direct: String = "say 'L: On Friday'", topic: String = "say -", gate: String = #"say '{\"q\":true,\"question\":\"When does the glass arrive?\",\"terms\":[\"glass\"],\"kind\":\"notes\"}'"#, answer: String = #"say 'L: On Friday\nS: 1'"#, limits: ClaudePool.Limits = .init()) throws {
        folder = try temporaryFolder()
        let notes = folder.appendingPathComponent("notes"), folder = folder
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try Data("# Dome\nThe glass of the dome arrives on Friday".utf8).write(to: notes.appendingPathComponent("dome.md"))
        claude = try FakeClaude(answer: #"""
        case "$line" in *"<said>"*) \#(topic);; *"<heard"*) \#(direct);; *utterance*) \#(gate);; *) \#(answer);; esac
        """#)
        let binary = claude.binary, speech = speech, call = call, microphone = microphone, room = room, time = time
        let world = HintWorld(
            now: { time.value }, claude: { binary }, limits: limits,
            projects: { ProjectList(home: homeFolder(folder.appendingPathComponent("home")), environment: [:], userHome: folder, recordings: $0) },
            speech: { launch in
                speech.launch = launch
                return speech
            }, call: { _, _ in call }, microphone: { _, _ in microphone }, room: { _, onEvent in
                room.onEvent.withLock { $0 = onEvent }
                return room
            }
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

    /// How many of those who answer in one go have woken up. Later their answers count too.
    private(set) var awake = 0, topicsAwake = false
    func count(_ event: String, _ fields: [String: Any]) { if event == "usage", fields["role"] as? String == "direct" { awake += 1 } else if event == "usage", fields["role"] as? String == "topic" { topicsAwake = true } }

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
        // One process has answered, the others may still be waking up.
        try await until { service.hints.phase != .starting }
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
        // A question that comes sooner does not wait for the one who tells it from the rest.
        try await until { service.hints.phase != .starting }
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

    @Test(.timeLimit(.minutes(1))) func outsideAMeetingAQuestionIsJustSaid() async throws {
        let stage = try Stage(direct: #"say 'Q: When does the glass arrive?\nL: On Friday\nS: 1'"#), service = stage.service
        service.journal = stage.count
        // Nobody knows yet whether there is a call.
        stage.recorder.othersUseMicrophone = nil
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        #expect(!stage.room.isOpen && stage.recorder.hintsWantMicrophone)
        stage.recorder.othersUseMicrophone = false
        service.recorderChanged()
        try await until { stage.room.isOpen }
        #expect(service.hints.phase == .room && service.states.keys.elementsEqual([.hint]) && !stage.microphone.isOpen)
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards[0].body.lead == "On Friday" && !stage.claude.lines("heard").contains { $0.contains("utterance") })
        // A dictation: neither its beginning, nor what the helper still has of it.
        stage.speech.say("Now who has made")
        stage.recorder.othersUseMicrophone = true
        service.recorderChanged()
        stage.speech.say("the dome of the base?")
        try await until { !stage.room.isOpen }
        stage.recorder.othersUseMicrophone = false
        service.recorderChanged()
        #expect(service.hints.phase == .paused)
        stage.time.value += 2
        service.recorderChanged()
        try await until { stage.room.isOpen }
        #expect(service.cards.count == 1 && stage.claude.lines("heard").count == 1)
        // The microphone goes: said once, and tried again when something has changed.
        stage.room.onEvent.withLock { $0 }(.failed("unplugged"))
        try await until { service.hints.trouble == .needsMicrophone && !stage.room.isOpen }
        service.accessChanged()
        try await until { stage.room.isOpen && service.hints.trouble == nil }
        // A call begins. The two never sound together.
        stage.recorder.call = OngoingCall(since: stage.time.value, eventID: nil)
        service.recorderChanged()
        while !stage.call.isOpen { try await Task.sleep(for: .milliseconds(1)) }
        #expect(!stage.room.isOpen)
        #expect(service.hints.phase == .meeting(isRecorded: false) && !stage.microphone.isOpen)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func aTopicGetsACardUnlessSomebodyAsks() async throws {
        let topic = #"say 'T: G, glass or steel\nL: Glass is lighter\nS: general'"#
        let stage = try Stage(direct: #"say 'Q: When does the glass arrive?\nL: On Friday\nS: 1'"#, topic: topic), service = stage.service
        var journal: [String] = []
        service.journal = { event, fields in
            journal.append(event)
            stage.count(event, fields)
        }
        func count(_ event: String) -> Int { journal.count { $0 == event } }
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 && stage.topicsAwake }
        stage.speech.say("We take plastic or glass for it.")
        try await until { service.cards.first?.isTopic == true }
        #expect(service.cards.map(\.question) == ["glass or steel"] && service.cards[0].body.source == "general knowledge")
        let file = stage.folder.appendingPathComponent("recording/hints.md")
        try await until { (try? String(contentsOf: file, encoding: .utf8))?.contains("Topic: glass or steel") == true }
        // The same words asked: the card with the topic does not count as the answer.
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.count == 2 && service.cards[1].status == .done }
        #expect(!service.cards[1].isTopic && count("topic_asked") == 1)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func inAWorkCallTheOwnerIsHeardAsLongAsItsProgramHearsHim() async throws {
        let stage = try Stage(), service = stage.service
        (stage.recorder.call, stage.recorder.callUsesMicrophone) = (OngoingCall(since: stage.time.value, eventID: nil), true)
        service.recorderChanged()
        service.setOn(true)
        try await until { stage.call.isOpen && stage.microphone.isOpen }
        #expect(service.hints.owner == .heard && stage.recorder.hintsWantMicrophone)
        // His question in the talk is no question to the hints. That needs the button, and the microphone is still open after it.
        stage.speech.say("When does the glass arrive?", .me)
        service.toggleMicrophone()
        stage.speech.say("Who has made the glass?", .me)
        service.toggleMicrophone()
        try await until { service.cards.first?.status == .done }
        #expect(service.cards.map(\.question) == ["Who has made the glass?"] && stage.microphone.isOpen && service.hints.owner == .heard)
        // He mutes himself there, comes back, and does not want to be heard here.
        stage.recorder.callUsesMicrophone = false
        service.recorderChanged()
        try await until { !stage.microphone.isOpen }
        #expect(service.hints.owner == .waiting && stage.call.isOpen)
        stage.recorder.callUsesMicrophone = true
        service.recorderChanged()
        try await until { stage.microphone.isOpen }
        service.hearOwner(false)
        try await until { !stage.microphone.isOpen }
        #expect(service.hints.owner == .muted && !stage.recorder.hintsWantMicrophone)
        try await stage.end()
    }

    /// The program of the call takes its microphone back while the last words of a question are on their way.
    @Test(.timeLimit(.minutes(1))) func afterAQuestionTheMicrophoneOpensAgainForTheCall() async throws {
        let stage = try Stage(), service = stage.service
        stage.recorder.call = OngoingCall(since: stage.time.value, eventID: nil)
        service.recorderChanged()
        service.setOn(true)
        try await until { stage.call.isOpen }
        service.toggleMicrophone()
        try await until { stage.microphone.isOpen }
        stage.speech.say("Who has made the glass?", .me)
        service.toggleMicrophone()
        stage.recorder.callUsesMicrophone = true
        service.recorderChanged()
        try await until { service.cards.first?.status == .done && service.hints.owner == .heard }
        // Closing it takes a moment, so an open one says nothing before that.
        try await Task.sleep(for: .milliseconds(400))
        #expect(stage.microphone.isOpen)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func aWholeQuestionTakenForHalfOfOneGetsItsCard() async throws {
        let stage = try Stage(direct: "say +"), service = stage.service
        service.journal = stage.count
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards.map(\.body.lead) == ["On Friday"] && stage.claude.lines("heard").count == 2)
        try await stage.end()
    }

    /// The first answer says that there is none, and names something close. That is not for the card while the search goes on.
    @Test(.timeLimit(.minutes(1))) func noCardSaysThereIsNoAnswerBeforeTheSearchIsOver() async throws {
        let none = #"say 'NONE\n- Plastic came'"#
        let deep = #"case "$line" in *"<files>"*) sleep 1; say 'NONE\n- Steel came on Monday\n- Plastic too';; *) \#(none);; esac"#
        let stage = try Stage(direct: #"say 'Q: When does the glass arrive?\nNONE\n- Plastic came'"#, answer: deep), service = stage.service
        var seen: [HintCard] = []
        service.onChange = { [unowned service] in seen += service.cards }
        service.journal = stage.count
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == CardStatus.none }
        service.ask("Who has made the glass?")
        try await until { service.cards.count == 2 && service.cards[1].status == CardStatus.none }
        #expect(service.cards.allSatisfy { $0.body == CardBody(lead: "Steel came on Monday", points: ["Plastic too"]) })
        #expect(seen.contains { $0.status == .waiting(.deeper) } && seen.allSatisfy { $0.status == CardStatus.none || $0.body.isEmpty })
        let style = CardStyle(color: Palette.hint, glow: 0, lang: .en), empty = HintCard(id: 1, question: "Who?", status: .none)
        #expect(CardText.body(of: service.cards[0], style).body.source == "no exact answer, this is the closest")
        #expect(CardText.body(of: empty, style).body == CardBody(lead: "There is no answer in the notes.", source: "the folders have been checked"))
        try await stage.end()
    }

    /// Of Bluetooth headphones the microphone of the Mac is taken, if it hears anything.
    @Test func headphonesKeepTheirSound() {
        let own = Microphones.Device(id: 1, transport: kAudioDeviceTransportTypeBuiltIn), ears = Microphones.Device(id: 2, transport: kAudioDeviceTransportTypeBluetooth)
        let desk = Microphones.Device(id: 3, transport: kAudioDeviceTransportTypeUSB)
        #expect(Microphones.choice(of: [ears, own, desk], usual: 2, isShut: false) == .own(1))
        #expect(Microphones.choice(of: [ears, own], usual: 2, isShut: true) == .nothing && Microphones.choice(of: [ears, desk], usual: 2, isShut: false) == .nothing)
        #expect(Microphones.choice(of: [ears, own], usual: 2, isShut: true, withHeadphones: true) == .usual(2))
        #expect(Microphones.choice(of: [ears, own, desk], usual: 3, isShut: false) == .usual(3) && Microphones.choice(of: [own], usual: nil, isShut: false) == .usual(nil))
        // The headphones have gone: the one that is open goes on.
        #expect(Microphones.Choice.own(1).isFine(for: .usual(1)) && !Microphones.Choice.usual(1).isFine(for: .own(1)))
    }

    @Test func theMicrophoneIsNotOpenedAllTheTime() {
        var limit = OpeningLimit()
        // Short dictations of the owner, one after another.
        #expect((0..<20).allSatisfy { limit.pause(at: Double($0), isUsual: true) == nil })
        #expect((0..<6).allSatisfy { limit.pause(at: Double($0) * 5) == nil })
        let first = limit.pause(at: 40), next = limit.pause(at: 70)
        #expect(first?.seconds == 60 && first?.isNew == true && next?.seconds == 30 && next?.isNew == false && limit.pause(at: 71, isUsual: true) != nil)
        #expect(limit.pause(at: 100) == nil)
    }

    /// The answer is on its way when it is noticed that he speaks to another program.
    @Test(.timeLimit(.minutes(1))) func theBeginningOfADictationGetsNoCard() async throws {
        let stage = try Stage(direct: #"sleep 1; say 'Q: When does the glass arrive?\nL: On Friday\nS: 1'"#), service = stage.service
        var journal: [String] = []
        service.journal = { event, fields in
            journal.append(event)
            stage.count(event, fields)
        }
        service.setOn(true)
        try await until { stage.room.isOpen && service.indexedFiles != nil && service.hints.phase == .room && stage.awake >= 3 }
        stage.speech.say("And when does the glass arrive?")
        try await until { stage.claude.lines("heard").count == 1 }
        // What this opening tells comes when it is closed already.
        stage.room.onEvent.withLock { $0 }(.failed("unplugged"))
        stage.recorder.othersUseMicrophone = true
        service.recorderChanged()
        try await until { journal.contains("direct") && !stage.room.isOpen }
        try await Task.sleep(for: .milliseconds(200))
        #expect(service.cards.isEmpty && !service.hints.isBusy && service.hints.trouble == nil && stage.claude.lines("heard").count == 1)
        // Now there are only headphones.
        stage.recorder.othersUseMicrophone = false
        service.recorderChanged()
        stage.time.value += 2
        service.recorderChanged()
        try await until { stage.room.isOpen }
        stage.room.onEvent.withLock { $0 }(.silent(.headphones))
        try await until { service.hints.phase == .headphones }
        service.toggleMicrophone()
        try await until { stage.room.usesHeadphones.withLock { $0 } }
        #expect(service.hints.phase == .room)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func aQuestionIsToldFromTheRestAndAnsweredInOneGo() async throws {
        let answer = #"""
        case "$line" in *"right?<"*) say '-';; *"of the?<"*) say '+';; *"pays for it?<"*) say 'F: Who pays for the glass? | glass, arrives';; \
        *) say 'Q: When does the glass arrive?\nL: On Friday\nS: 1';; esac
        """#
        let stage = try Stage(direct: answer), service = stage.service
        var journal: [String] = []
        service.journal = { event, fields in
            journal.append(event)
            stage.count(event, fields)
        }
        try stage.record()
        service.setOn(true)
        // The processes and the notes are ready.
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        func heard(_ word: String) -> Int { stage.claude.lines("heard").count { $0.contains(word) } }
        stage.speech.say("The glass is late, right?")
        try await until { journal.contains("direct") }
        #expect(service.cards.isEmpty)
        // Its other half comes later, and both go together.
        stage.speech.say("And when does the glass of the?")
        try await until { journal.count { $0 == "direct" } == 2 }
        stage.speech.say("dome arrive?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards[0].question == "When does the glass arrive?" && service.cards[0].body.source.contains("dome.md"))
        #expect(heard("utterance") == 0 && heard("<question>") == 0 && heard("of the? dome arrive?") == 1)
        // Asked again after it was closed.
        service.close(service.cards[0].id)
        stage.speech.say("So when does the glass arrive?")
        try await until { journal.contains("dropped") }
        #expect(service.cards.isEmpty)
        stage.speech.say("Who pays for it?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards[0].question == "Who pays for the glass?" && heard("utterance") == 0 && heard("<question>") == 1)
        try await stage.end()
    }

    /// The gate gets it instead, and what comes later comes to nobody.
    @Test(.timeLimit(.minutes(1))) func aDirectAnswerThatIsLateIsNoSecondOne() async throws {
        var limits = ClaudePool.Limits()
        (limits.head, limits.gate) = (.milliseconds(300), .seconds(20))
        let stage = try Stage(direct: #"sleep 1; say 'Q: Which glass?\nL: Late\nS: 1'"#, limits: limits), service = stage.service
        service.journal = stage.count
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == .done }
        try await Task.sleep(for: .milliseconds(1200))
        #expect(service.cards.map(\.body.lead) == ["On Friday"] && service.hints.trouble == nil)
        // Switched off in the middle of the next one.
        stage.speech.say("And who has made the glass?")
        try await until { stage.claude.lines("heard").count { $0.contains("<heard") } == 2 }
        service.setOn(false)
        try await Task.sleep(for: .milliseconds(500))
        #expect(service.cards.count == 1 && service.hints.phase == .off)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func anEarlyAnswerWaitsForItsQuestion() async throws {
        let answer = #"""
        case "$line" in *"captain?<"*) say 'F: Who is the captain of the rocket? | captain';; *"pilot"*) say 'Q: Is that wrong?\nL: Wrong\nS: 1';; \
        *) say 'Q: When does the glass arrive?\nL: On Friday\nS: 1';; esac
        """#
        let stage = try Stage(direct: answer), service = stage.service
        var journal: [String] = []
        service.journal = { event, fields in
            journal.append(event)
            stage.count(event, fields)
        }
        func count(_ event: String) -> Int { journal.count { $0 == event } }
        func asked() -> Int { stage.claude.lines("heard").count { $0.contains("<heard") } }
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        // Whole before anybody knows that it is a question.
        stage.speech.begin("And when does the glass arrive?")
        try await until { asked() == 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(service.cards.isEmpty && count("direct") == 0 && count("question") == 0)
        stage.speech.say("And when does the glass arrive?")
        try await until { service.cards.first?.status == .done }
        #expect(service.cards[0].body.lead == "On Friday" && asked() == 1)
        // It was none, and then it goes on with other words. A third one is not asked too early.
        stage.speech.begin("Who is the pilot of it?")
        stage.speech.takeBack()
        try await until { asked() == 2 }
        stage.speech.begin("Who is the pilot of the rocket?")
        try await until { asked() == 3 }
        stage.speech.begin("Who is the pilot of the rocket now?")
        stage.speech.say("Who is the pilot of the rocket now, the captain?")
        try await until { service.cards.count == 2 && service.cards.allSatisfy { $0.status == .done } }
        #expect(Set(service.cards.map(\.question)) == ["When does the glass arrive?", "Who is the captain of the rocket?"] && count("early") == 3 && count("early_dropped") == 2 && asked() == 4)
        // Switched off while one is on its way.
        stage.speech.begin("Who has made the glass?")
        service.setOn(false)
        stage.speech.say("Who has made the glass?")
        try await Task.sleep(for: .milliseconds(300))
        #expect(service.cards.count == 2 && count("direct") == 2 && service.hints.trouble == nil)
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
            "--hints-replay", "a.wav", "--me", "b.wav", "--from", "01:30", "--to", "2:00", "--hint-mode", "work", "--folders", "/moon,/mars", "--no-main-folder", "--no-claude", "--no-topics"
        ])
        #expect(options.others == "a.wav" && options.me == "b.wav" && options.from == 90 && options.to == 120)
        #expect(options.mode == .work && options.folders == ["/moon", "/mars"] && !options.hasMainFolder && !options.usesClaude && !options.followsTopics)
        for wrong in [["--hints-replay"], ["--hints-replay", "a", "--from", "90"], ["--hints-replay", "a", "--from", "2:00", "--to", "1:00"], ["--hints-replay", "a", "--demo"]] {
            #expect(throws: LaunchOptions.Problem.self) { try HintsReplayOptions(wrong) }
        }
    }
}

/// What is said after a question. One after the other: each of them starts eight processes.
@MainActor @Suite(.serialized)
struct HintExplanationTests {
    /// A meeting whose questions are answered by `script`, and what the journal has said.
    private func explained(_ script: String, gate: String = "say '{}'", answer: String, limits: ClaudePool.Limits = .init(), _ act: (Stage, Shared<[String]>) async throws -> Void) async throws {
        let stage = try Stage(direct: #"case "$line" in \#(script) esac"#, gate: gate, answer: answer, limits: limits), service = stage.service, journal = Shared<[String]>([])
        service.journal = { event, fields in
            journal.edit { $0.append(event + (event == "kept" ? " " + (fields["why"] as? String ?? "") : "")) }
            stage.count(event, fields)
        }
        service.settings.hints.mode = .interview
        try stage.record()
        service.setOn(true)
        try await until { service.indexedFiles != nil && service.hints.phase != .starting && stage.awake >= 3 }
        try await act(stage, journal)
        try await stage.end()
    }

    private func saved(_ stage: Stage) -> String { (try? String(contentsOf: stage.folder.appendingPathComponent("recording/hints.md"), encoding: .utf8)) ?? "" }

    @Test(.timeLimit(.minutes(1))) func anExplanationBeforeTheFirstWordsTakesTheQuestionOver() async throws {
        let script = #"*"<asked>"*) say 'Q+: Glass or steel for the dome?\nL: Steel\nS: general';; *) say 'F: What is best for the dome? | dome';;"#
        try await explained(script, answer: "sleep 2; say 'L: On Friday'") { stage, journal in
            let service = stage.service
            var seen: Set<String> = []
            service.onChange = { [unowned service] in seen.formUnion(service.cards.map(\.body.lead)) }
            stage.speech.say("What is best for the dome?")
            stage.speech.say("Glass or steel?", lasting: 0.01)
            try await until { service.cards.first?.status == .done && journal.value.contains("clarified") }
            #expect(service.cards.map(\.question) == ["Glass or steel for the dome?"] && service.cards[0].body.lead == "Steel" && !seen.contains("On Friday"))
            try await until { saved(stage).contains("Steel") }
            #expect(!saved(stage).contains("What is best"))
        }
    }

    @Test(.timeLimit(.minutes(1))) func anExplanationAfterTheAnswerReplacesItOnce() async throws {
        let script = #"*"<asked>"*) sleep 1; say 'Q+: Was the dome of the base shipped?\nL: It is there already\nS: general';; *) say 'Q: What have we done?\nL: A dome\nS: general';;"#
        try await explained(script, answer: "say NONE") { stage, journal in
            let service = stage.service
            stage.speech.say("What have we done?")
            try await until { service.cards.first?.status == .done }
            let id = service.cards[0].id
            service.pin(id, true)
            var seen: [String] = []
            service.onChange = { [unowned service] in seen += service.cards.map { $0.question + $0.body.lead } }
            stage.speech.say("We wanted to ship the dome of the base", lasting: 0.01)
            try await until { journal.value.contains("clarified") }
            #expect(service.cards.map(\.id) == [id] && service.cards[0].isPinned && service.cards[0].status == .done)
            #expect(Set(seen).isSubset(of: ["What have we done?A dome", "Was the dome of the base shipped?It is there already"]))
            #expect(service.cards[0].body.lead == "It is there already")
            try await until { saved(stage).contains("It is there already") }
            #expect(!saved(stage).contains("A dome"))
        }
    }

    /// The one that does both at once is too slow for the options. Whoever is asked instead knows of the first card too.
    @Test(.timeLimit(.minutes(1))) func anExplanationThatGoesTheOtherWayUpdatesTheSameCard() async throws {
        let script = #"*"<asked>"*) say 'Hm';; *) say 'Q: What is best for the dome?\nL: Glass\nS: general';;"#
        let gate = #"case "$line" in *asked*) say '{\"q\":true,\"same\":true,\"question\":\"Glass or steel for the dome?\",\"kind\":\"general\"}';; *) say '{\"q\":false}';; esac"#
        try await explained(script, gate: gate, answer: #"say 'L: Steel\nS: general'"#) { stage, journal in
            let service = stage.service
            stage.speech.say("What is best for the dome?")
            try await until { service.cards.first?.status == .done }
            stage.speech.say("Glass or steel?", lasting: 0.01)
            try await until { journal.value.contains("clarified") }
            #expect(service.cards.map(\.question) == ["Glass or steel for the dome?"] && service.cards[0].body.lead == "Steel")
        }
    }

    /// He has closed the first card, and nearly all words of the new question are those of the old one.
    @Test(.timeLimit(.minutes(1))) func aQuestionAboutAClosedCardGetsItsOwn() async throws {
        let script = #"*"<asked>"*) say 'Q+: What is best for the dome of the base, glass?\nL: Steel\nS: general';; *) say 'Q: What is best for the dome of the base?\nL: Glass\nS: general';;"#
        try await explained(script, answer: "say NONE") { stage, journal in
            let service = stage.service
            stage.speech.say("What is best for the dome of the base?")
            try await until { service.cards.first?.status == .done }
            service.close(service.cards[0].id)
            stage.speech.say("Is it glass?", lasting: 0.01)
            try await until { service.cards.first?.status == .done }
            #expect(service.cards.map(\.question) == ["What is best for the dome of the base, glass?"] && service.cards[0].body.lead == "Steel")
            #expect(!journal.value.contains("kept closed") && !journal.value.contains("clarified"))
        }
    }

    /// Two answers are being written, the third card waits, and a fourth question takes its place.
    @Test(.timeLimit(.minutes(1))) func aCardThatGoesWhileItIsExplainedLeavesNothingBehind() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let go = folder.appendingPathComponent("go"), hold = "while [ ! -e '\(go.path)' ]; do sleep 0.1; done"
        // The later one stands first: a message holds what was said before it too. The notes have something for all.
        let script = "*fuel*) say 'F: Where is the fuel? | glass, dome, Friday';; *paint*) \(hold); say 'Q+: Which paint does the moon need?\\nL: White\\nS: general';; "
            + "*moon*) say 'F: How far is the moon? | glass, dome, Friday';; *captain*) say 'F: Who is the captain? | glass, dome, Friday';; *) say 'F: How does the hatch work? | glass, dome, Friday';;"
        var limits = ClaudePool.Limits()
        limits.mostWaiting = 1
        (limits.head, limits.firstWords, limits.answer) = (.seconds(40), .seconds(40), .seconds(40))
        try await explained(script, answer: "\(hold); say 'L: Yes\\nS: general'", limits: limits) { stage, journal in
            let service = stage.service
            for (count, question) in ["How does the hatch work?", "Who is the captain?", "How far is the moon?"].enumerated() {
                stage.speech.say(question, lasting: 0.01)
                try await until { service.cards.count == count + 1 && journal.value.count { $0 == "search" } == count + 1 }
            }
            stage.speech.say("We wanted to paint it", lasting: 0.01)
            try await until { stage.claude.lines("heard").contains { $0.contains("paint") } }
            stage.speech.say("Where is the fuel?", lasting: 0.01)
            try await until { journal.value.contains("dropped") }
            try Data().write(to: go)
            try await until { journal.value.contains("kept not for the hints") && !service.hints.isBusy && service.cards.count == 3 }
            #expect(service.cards.map(\.question) == ["How does the hatch work?", "Who is the captain?", "Where is the fuel?"])
        }
    }

    /// Without a mark, right after another question.
    @Test(.timeLimit(.minutes(1))) func aRequestAfterAQuestionGoesItsUsualWayAtOnce() async throws {
        let script = #"*) say 'Q: What is best for the dome?\nL: Glass\nS: general';;"#
        let gate = #"say '{\"q\":true,\"question\":\"How does the hatch work?\",\"kind\":\"general\"}'"#
        try await explained(script, gate: gate, answer: #"say 'L: It turns\nS: general'"#) { stage, journal in
            let service = stage.service
            stage.speech.say("What is best for the dome?")
            try await until { service.cards.first?.status == .done }
            stage.speech.say("Tell me how the hatch works.", lasting: 0.01)
            try await until { service.cards.count == 2 && service.cards[1].status == .done }
            #expect(service.cards.map(\.body.lead) == ["Glass", "It turns"])
            #expect(stage.claude.lines("heard").count { $0.contains("utterance") && $0.contains("asked") } == 1 && !stage.claude.lines("heard").contains { $0.contains("<asked>") })
        }
    }

    /// Outside a meeting. Both what explains the question and a new one are on their way.
    @Test(.timeLimit(.minutes(1))) func theBeginningOfADictationExplainsNothing() async throws {
        let direct = #"case "$line" in *"<asked>"*captain*) sleep 1; say 'Q: Who is the captain?\nL: A cat\nS: general';; *"<asked>"*) sleep 1; say 'Q+: Was it shipped?\nL: Yes\nS: general';; *) say 'Q: What have we done?\nL: A dome\nS: general';; esac"#
        let stage = try Stage(direct: direct), service = stage.service
        var journal: [String] = []
        service.journal = { event, fields in
            journal.append(event + (event == "kept" ? " " + (fields["why"] as? String ?? "") : ""))
            stage.count(event, fields)
        }
        service.setOn(true)
        try await until { stage.room.isOpen && service.indexedFiles != nil && service.hints.phase == .room && stage.awake >= 3 }
        stage.speech.say("What have we done?")
        try await until { service.cards.first?.status == .done }
        stage.speech.say("We wanted to ship it", lasting: 0.01)
        try await until { stage.claude.lines("heard").count == 2 }
        stage.speech.say("Who is the captain?", lasting: 0.01)
        try await until { stage.claude.lines("heard").count == 3 }
        stage.recorder.othersUseMicrophone = true
        service.recorderChanged()
        try await until { journal.count { $0 == "direct" } == 3 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(service.cards.map(\.body.lead) == ["A dome"] && journal.contains("kept not for the hints") && !journal.contains("clarified") && !service.hints.isBusy)
        try await stage.end()
    }

    @Test(.timeLimit(.minutes(1))) func theOldAnswerStaysWhenThereIsNoBetterOne() async throws {
        let script = #"*"<asked>"*closed*) sleep 1; say 'Q+: Was it closed?\nL: Yes\nS: general';; *"<asked>"*captain*) say 'Q: Who is the captain?\nL: A cat\nS: general';; "#
            + #"*"<asked>"*) say 'Q+: Was it shipped?\nNONE\n- A boat';; *paid*) say 'Q: Who has paid?\nL: The moon\nS: general';; *) say 'Q: What have we done?\nL: A dome\nS: general';;"#
        try await explained(script, answer: "say NONE") { stage, journal in
            let service = stage.service
            stage.speech.say("What have we done?")
            try await until { service.cards.first?.status == .done }
            stage.speech.say("We wanted to ship it", lasting: 0.01)
            try await until { journal.value.contains("kept nothing in the notes") }
            #expect(service.cards.map(\.body.lead) == ["A dome"] && service.cards[0].question == "What have we done?")
            // One that stands for itself gets its own card.
            stage.speech.say("Who has paid for it?", lasting: 0.01)
            try await until { service.cards.count == 2 && service.cards[1].status == .done }
            stage.speech.say("And who is the captain?", lasting: 0.01)
            try await until { service.cards.count == 3 && service.cards[2].status == .done }
            #expect(service.cards.map(\.body.lead) == ["A dome", "The moon", "A cat"] && !journal.value.contains("clarified"))
            // He closes the card while the better answer is on its way.
            stage.speech.say("The hatch was closed then", lasting: 0.01)
            let before = stage.claude.lines("heard").count
            try await until { stage.claude.lines("heard").count > before }
            service.close(service.cards[2].id)
            try await until { journal.value.contains("kept closed") }
            #expect(service.cards.count == 2 && !journal.value.contains("clarified"))
        }
    }
}
