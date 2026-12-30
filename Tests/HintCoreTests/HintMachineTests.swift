import Foundation
@testable import HintCore
import Testing

private let now = Date(timeIntervalSince1970: 1_790_000_000)

struct HintMachineTests {
    @Test func onlyWhatWasSwitchedOnInAMeetingEndsWithIt() {
        for isEarly in [true, false] {
            var machine = HintMachine()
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
        // Also when the hints are off.
        #expect(machine.take(.microphone, now: now) == [.start, .listen(.init(me: .own))] && machine.phase == .hearing)
        _ = machine.take(.phrase("When is"), now: now + 2)
        _ = machine.take(.speech, now: now + 3)
        #expect(machine.take(.tick, now: now + 4).isEmpty)
        _ = machine.take(.phrase("the launch?"), now: now + 5)
        #expect(machine.state().heard == "When is the launch?" && machine.nextDeadline == now + 6.2)
        #expect(machine.take(.tick, now: now + 6.2) == [.ask("When is the launch?"), .listen(.nothing)] && machine.phase == .starting)

        _ = machine.take(.microphone, now: now + 10)
        _ = machine.take(.speech, now: now + 11)
        #expect(machine.take(.microphone, now: now + 12) == [.flush])
        #expect(machine.take(.phrase("Who?"), now: now + 12.5).isEmpty)
        #expect(machine.take(.quiet, now: now + 12.6) == [.ask("Who?"), .listen(.nothing)])
        #expect(machine.take(.typed("  "), now: now).isEmpty && machine.take(.setOn(false), now: now) == [.stop])
        #expect(machine.take(.typed("Why?"), now: now) == [.start, .ask("Why?")] && machine.isOn)
    }
}

struct CardDeckTests {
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
