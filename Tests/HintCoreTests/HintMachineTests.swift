import Foundation
@testable import HintCore
import Testing

private let now = Date(timeIntervalSince1970: 1_790_000_000)

struct HintMachineTests {
    @Test func onlyWhatWasSwitchedOnInAMeetingEndsWithIt() {
        for isEarly in [true, false] {
            var machine = HintMachine()
            // Nobody listens to the room.
            _ = machine.take(.others(useMicrophone: true), now: now)
            if isEarly { #expect(machine.take(.setOn(true), now: now) == [.start]) }
            let begun = machine.take(.meeting(isOn: true, isRecorded: false), now: now)
            if !isEarly { #expect(begun.isEmpty && machine.take(.setOn(true), now: now) == [.start, .listen(.init(others: .own))]) }
            _ = machine.take(.warm(true), now: now)
            #expect(machine.phase == .meeting(isRecorded: false))
            #expect(machine.take(.meeting(isOn: true, isRecorded: true), now: now) == [.listen(.init(others: .recording, me: .recording))])
            // The connection is lost for a moment.
            #expect(machine.take(.meeting(isOn: false, isRecorded: false), now: now).isEmpty && machine.phase == .meeting(isRecorded: true))
            _ = machine.take(.meeting(isOn: true, isRecorded: false), now: now + 5)
            #expect(machine.take(.tick, now: now + 11).isEmpty && machine.nextDeadline == nil)
            _ = machine.take(.meeting(isOn: false, isRecorded: false), now: now + 20)
            #expect(machine.take(.tick, now: now + 29).isEmpty && machine.nextDeadline == now + 30)
            #expect(machine.take(.tick, now: now + 30) == [.listen(.nothing)] + (isEarly ? [] : [.stop]) && machine.isOn == isEarly)
        }
    }

    @Test func theOwnersQuestionEndsWithAPauseOrTheButton() {
        var machine = HintMachine()
        _ = machine.take(.meeting(isOn: true, isRecorded: false), now: now)
        // Also when the hints are off.
        #expect(machine.take(.microphone, now: now) == [.start, .listen(.init(others: .own, me: .own))] && machine.phase == .hearing)
        _ = machine.take(.phrase("When is"), now: now + 2)
        _ = machine.take(.speech, now: now + 3)
        #expect(machine.take(.tick, now: now + 4).isEmpty)
        _ = machine.take(.phrase("the launch?"), now: now + 5)
        #expect(machine.state().heard == "When is the launch?" && machine.nextDeadline == now + 6.2)
        #expect(machine.take(.tick, now: now + 6.2) == [.ask("When is the launch?"), .listen(.init(others: .own))] && machine.phase == .starting)

        _ = machine.take(.microphone, now: now + 10)
        _ = machine.take(.speech, now: now + 11)
        #expect(machine.take(.microphone, now: now + 12) == [.flush])
        #expect(machine.take(.phrase("Who?"), now: now + 12.5).isEmpty)
        #expect(machine.take(.quiet, now: now + 12.6) == [.ask("Who?"), .listen(.init(others: .own))])
        #expect(machine.take(.typed("  "), now: now).isEmpty && machine.take(.setOn(false), now: now) == [.listen(.nothing), .stop])
        #expect(machine.take(.typed("Why?"), now: now) == [.start, .ask("Why?"), .listen(.init(others: .own))] && machine.isOn)
    }

    @Test func outsideAMeetingItListensUntilSomebodyElseNeedsTheMicrophone() {
        let room = HintMachine.Effect.listen(.init(others: .room)), nothing = HintMachine.Effect.listen(.nothing)
        var machine = HintMachine()
        // Nobody knows yet whether there is a call.
        #expect(machine.take(.microphone, now: now) == [.start] && machine.take(.unsure, now: now).isEmpty && machine.nextDeadline == now + 5)
        _ = machine.take(.warm(true), now: now)
        #expect(machine.phase == .checking)
        #expect(machine.take(.others(useMicrophone: false), now: now) == [room] && machine.phase == .room && machine.state().microphone == .mute)
        // A dictation, and a moment after it.
        #expect(machine.take(.others(useMicrophone: true), now: now + 5) == [.forgetTheLast, nothing] && machine.phase == .paused)
        #expect(machine.take(.others(useMicrophone: false), now: now + 9).isEmpty && machine.nextDeadline == now + 10)
        #expect(machine.take(.tick, now: now + 10) == [room] && machine.nextDeadline == nil)
        // Off stays off, also after a meeting.
        #expect(machine.take(.microphone, now: now + 11) == [nothing] && machine.phase == .ready && machine.state().microphone == .listen)
        #expect(machine.take(.meeting(isOn: true, isRecorded: false), now: now + 20) == [.listen(.init(others: .own))])
        _ = machine.take(.meeting(isOn: false, isRecorded: false), now: now + 30)
        #expect(machine.take(.tick, now: now + 40) == [nothing] && machine.take(.microphone, now: now + 41) == [room])
        // It does not work: one try after each reason to try again.
        #expect(machine.take(.deaf, now: now + 42) == [nothing] && machine.take(.tick, now: now + 60).isEmpty)
        #expect(machine.take(.microphoneBack, now: now + 61) == [room] && machine.take(.setOn(false), now: now + 62) == [nothing, .stop])
    }

    @Test func aQuestionByVoiceDoesNotCloseTheMicrophoneOfAWorkCall() {
        let both = HintMachine.Listening(others: .own, me: .aside)
        var machine = HintMachine()
        _ = machine.take(.followsTalk(true), now: now)
        _ = machine.take(.callMicrophone(isOpen: true), now: now)
        _ = machine.take(.meeting(isOn: true, isRecorded: false), now: now)
        #expect(machine.take(.setOn(true), now: now) == [.start, .listen(both)] && machine.state().owner == .heard)
        #expect(machine.take(.microphone, now: now + 1).isEmpty && machine.take(.microphone, now: now + 2) == [.flush])
        _ = machine.take(.phrase("Who?"), now: now + 2.5)
        #expect(machine.take(.quiet, now: now + 2.6) == [.ask("Who?")] && machine.state().owner == .heard)
        // Muted there and here. It ends with the call, and in an interview nobody listens to him.
        #expect(machine.take(.callMicrophone(isOpen: false), now: now + 3) == [.listen(.init(others: .own))] && machine.state().owner == .waiting)
        #expect(machine.take(.hearOwner(false), now: now + 4).isEmpty && machine.take(.callMicrophone(isOpen: true), now: now + 5).isEmpty)
        #expect(machine.take(.hearOwner(true), now: now + 6) == [.listen(both)])
        #expect(machine.take(.followsTalk(false), now: now + 7) == [.listen(.init(others: .own))] && machine.state().owner == .apart)
    }

    @Test func bluetoothHeadphonesNeedAWordOfTheOwner() {
        var machine = HintMachine()
        _ = machine.take(.setOn(true), now: now)
        _ = machine.take(.warm(true), now: now)
        // The system does not tell who uses the microphone.
        #expect(machine.take(.tick, now: now + 4.9).isEmpty && machine.take(.tick, now: now + 5) == [.listen(.init(others: .room))])
        #expect(machine.take(.room(.headphones), now: now + 6).isEmpty && machine.phase == .headphones && !machine.hearsRoom)
        #expect(machine.state().microphone == .listen && machine.take(.microphone, now: now + 7) == [.useHeadphones])
        #expect(machine.phase == .room && machine.state().microphone == .mute && machine.nextDeadline == nil)
    }

    @Test func aQuestionOutlivesTheMeetingItWasBegunIn() {
        for isEarly in [true, false] {
            var machine = HintMachine()
            _ = machine.take(.others(useMicrophone: false), now: now)
            if isEarly { _ = machine.take(.setOn(true), now: now) }
            _ = machine.take(.meeting(isOn: true, isRecorded: false), now: now)
            _ = machine.take(.setOn(true), now: now)
            _ = machine.take(.microphone, now: now)
            _ = machine.take(.meeting(isOn: false, isRecorded: false), now: now + 1)
            _ = machine.take(.phrase("Who is"), now: now + 10.5)
            _ = machine.take(.tick, now: now + 11)
            #expect(machine.phase == .hearing)
            #expect(machine.take(.tick, now: now + 12).first == .ask("Who is") && machine.isOn)
            // Then it goes on as it was switched on.
            #expect(isEarly ? machine.hearsRoom : machine.take(.tick, now: now + 42) == [.listen(.nothing), .stop])
        }
    }
}

struct CardDeckTests {
    @Test func oneTopicGivesWayToTheNextAndToEveryAnswer() {
        var deck = CardDeck(life: 60)
        let body = CardBody(lead: "Glass is lighter")
        #expect(deck.showTopic("glass or steel", body, now: now) != nil && deck.showTopic("glass for the dome", body, now: now) != nil)
        #expect(deck.cards.map(\.question) == ["glass for the dome"] && deck.repeated("Which glass for the dome?", now: now) == nil && deck.turn(now: now) == now)
        deck.pin(deck.cards[0].id, true, now: now)
        #expect(deck.showTopic("steel", body, now: now) != nil && deck.cards.count == 2)
        for number in 0..<7 { deck.add("Question \(number)", isOwn: false, now: now) }
        #expect(deck.cards.count == 8 && deck.cards.filter(\.isTopic).map(\.isPinned) == [true] && deck.showTopic("glass", body, now: now) == nil)
    }

    @Test func thePointerStopsTheTimeAndAPinnedCardStays() {
        var deck = CardDeck(life: 60)
        let first = deck.add("What is the dome made of?", isOwn: false, now: now), second = deck.add("Who pays?", isOwn: true, now: now)
        #expect(deck.isBusy && deck.nextEnd == nil)
        deck.update(first, body: CardBody(lead: "Glass"), status: .done, now: now)
        deck.update(second, status: .none, now: now + 10)
        deck.hover(first, true, now: now + 20)
        deck.pin(second, true, now: now + 20)
        #expect(!deck.isBusy && deck[first]?.timer == .paused(left: 40) && deck.expire(now: now + 100).isEmpty)
        deck.hover(first, false, now: now + 100)
        #expect(deck.nextEnd == now + 140 && deck.expire(now: now + 140) == [first] && deck.cards.map(\.id) == [second])
    }

    @Test func theSameQuestionGetsNoSecondCard() {
        var deck = CardDeck(life: 60)
        let first = deck.add("Когда приедет стекло для купола?", isOwn: false, now: now)
        deck.update(first, status: .done, now: now)
        #expect(deck.repeated("А когда приедет стекло купола", now: now + 20) == first && deck.nextEnd == now + 80)
        #expect(deck.repeated("Когда приедет краска?", now: now + 20) == nil && deck.repeated("Когда приедет стекло купола?", now: now + 130) == nil)
        #expect(deck.repeated("А ещё когда приедет стекло купола?", now: now + 20) == nil)
        let why = deck.add("Для чего нужен купол?", isOwn: false, now: now)
        #expect(deck.repeated("Для чего нужны купола?", now: now + 20) == why && deck.repeated("Сколько весит купол?", now: now + 20) == nil)
        deck.remove(first)
        let second = deck.add("Когда приедет стекло купола?", isOwn: false, now: now + 20)
        #expect(deck.repeated("Когда приедет стекло купола?", now: now + 30) == second)
        deck.update(second, status: .none, now: now + 40)
        #expect(deck.repeated("Когда приедет стекло купола?", now: now + 50) == nil)
        for number in 0..<9 { deck.add("Question \(number)", isOwn: false, now: now) }
        #expect(deck.cards.count == 8 && deck.turn(now: now) == now && deck.turn(now: now + 1) == now + 1.5)
    }
}
