@testable import HintCore
import Testing

private func said(_ start: Double, _ end: Double, _ text: String, _ voice: Voice = .them) -> Utterance { Utterance(voice: voice, start: start, end: end, text: text) }
private func request(_ said: Utterance) -> GateRequest { GateRequest(id: 1, voice: said.voice, utterance: said.text, context: [], previous: "", end: said.end) }

struct ClarityTests {
    private let question = said(0, 2, "What have we done now?")

    private func asked(_ parts: Utterance...) -> Clarity {
        var clarity = Clarity()
        clarity.add(question, now: 2, isPending: true)
        clarity.begin(request(question))
        for part in parts { clarity.add(part, now: part.end, isPending: false) }
        // The card comes later than some of the words.
        clarity.decided(request(question), isQuestion: true)
        clarity.opened(7, "What have we done now?", voice: .them, end: 2)
        return clarity
    }

    private func due(_ clarity: inout Clarity, _ now: Double, open: Utterance? = nil, isGoingOn: Bool = false) -> Clarity.Due? {
        clarity.due(now: now) { _ in (open, isGoingOn) }
    }

    @Test func whatFollowsIsCollectedUntilHeIsThrough() {
        var clarity = asked(said(3, 5, "We wanted to ship the dome"), said(5.8, 7, "but it is there already"))
        #expect(due(&clarity, 8.1) == nil && clarity.nextDeadline { _ in (nil, false) } == 8.2)
        guard let found = due(&clarity, 8.2) else { return #expect(Bool(false)) }
        #expect(found.card == 7 && found.request.utterance == "We wanted to ship the dome but it is there already" && found.ends == [5, 7])
        #expect(found.request.explains?.question == "What have we done now?" && due(&clarity, 20) == nil)
        // It has changed nothing, but what comes next may.
        clarity.nothingNew(found.id)
        #expect(due(&clarity, 20) == nil)
        clarity.add(said(8.3, 9, "and on Mars too"), now: 9, isPending: false)
        #expect(due(&clarity, 20)?.request.utterance == "and on Mars too")
        clarity.update(found.id)
        #expect(!clarity.isReading(found.id) && clarity.card(of: found.id) == nil && clarity.knows(card: 7))
        // Somebody who does not stop is not waited for.
        clarity = asked(said(3, 5, "We wanted to ship the dome"))
        let rest = said(5.8, 9, "but it is there already and")
        #expect(due(&clarity, 8.9, open: rest, isGoingOn: true) == nil && due(&clarity, 9, open: rest, isGoingOn: true)?.ends == [5, 9])
    }

    @Test func whatMayBeAQuestionGoesItsOwnWayFirst() {
        var clarity = asked(said(3, 5, "For the dome"))
        let options = said(5.8, 7, "Glass or steel?")
        clarity.add(options, now: 7, isPending: true)
        // With what was said in between.
        #expect(clarity.explained(by: request(options))?.question == "What have we done now? For the dome")
        clarity.begin(request(options))
        #expect(due(&clarity, 20) == nil)
        var other = clarity
        // It was none: then it is a part of the explanation.
        clarity.decided(request(options), isQuestion: false)
        #expect(due(&clarity, 20)?.request.utterance == "For the dome Glass or steel?")
        // It was one of its own: what stands before it belongs to the first, and what follows to itself.
        other.decided(request(options), isQuestion: true)
        other.opened(8, "Glass or steel?", voice: .them, end: 7)
        other.add(said(8, 9, "It has to be light"), now: 9, isPending: false)
        #expect(due(&other, 10.2)?.request.utterance == "For the dome")
        #expect(due(&other, 10.2)?.card == 8 && due(&other, 10.2) == nil)
    }

    @Test func whatTheQueueHasGivenUpIsNotWaitedFor() {
        var clarity = asked(said(3, 4, "For the dome")), queue = GateQueue()
        let first = said(4.2, 5, "Tell me about glass")
        for text in [first] + (1...4).map({ said(5 + Double($0), 5.5 + Double($0), "Who is number \($0)?") }) {
            #expect(queue.add(text) == nil)
            if text == first { clarity.add(text, now: 5, isPending: true) }
        }
        clarity.settle { queue.hasOpen($0) }
        #expect(!queue.hasOpen(first) && due(&clarity, 20)?.request.utterance == "For the dome Tell me about glass")
        // Somebody is being asked about this one.
        clarity = asked()
        let next = said(3, 4, "Who is number one?")
        queue = GateQueue()
        queue.add(next)
        clarity.add(next, now: 4, isPending: true)
        let request = queue.next(now: 4)
        clarity.settle { queue.hasOpen($0) }
        #expect(request != nil && queue.hasOpen(next) && due(&clarity, 20) == nil)
    }

    @Test func notEverythingBelongsToTheQuestion() {
        let late = said(6.1, 8, "We wanted to ship the dome"), filler = said(3, 3.5, "well yes"), other = said(2.5, 3, "I see", .me)
        for parts in [[late], [filler], [other, said(3.2, 5, "We wanted to ship the dome")]] {
            var clarity = asked()
            for part in parts { clarity.add(part, now: part.end, isPending: false) }
            #expect(due(&clarity, 20) == nil && !clarity.isCollecting { _ in (nil, false) })
        }
        // A dictation has begun while somebody reads it.
        var clarity = asked(said(3, 5, "We wanted to ship the dome"))
        let found = due(&clarity, 7)
        clarity.forgetOthers(since: 4.5)
        #expect(found.map { clarity.isReading($0.id) } == false && !clarity.knows(card: 7))
    }
}
