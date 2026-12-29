import Foundation
@testable import HintCore
import Testing

private func phrase(_ start: Double, _ end: Double, _ text: String, _ voice: Voice = .them) -> HeardPhrase {
    HeardPhrase(voice: voice, start: start, end: end, text: text)
}

private func said(_ start: Double, _ end: Double, _ text: String, _ voice: Voice = .them) -> Utterance {
    Utterance(voice: voice, start: start, end: end, text: text)
}

struct UtteranceJoinerTests {
    @Test func aShortPauseJoinsAndALongOneDivides() {
        var joiner = UtteranceJoiner()
        joiner.add(phrase(1, 2, "Расскажите."))
        #expect(joiner.closed(now: 2.3).isEmpty)
        joiner.speechBegan(.them, at: 2.4)
        // Longer than the pause, but somebody speaks.
        #expect(joiner.closed(now: 4).isEmpty)
        joiner.add(phrase(2.4, 4.2, "Как бы вы выбирали между?"))
        #expect(joiner.nextDeadline == 4.9 && joiner.closed(now: 5).map(\.text) == ["Расскажите. Как бы вы выбирали между?"])
        joiner.add(phrase(7, 8, "One."))
        joiner.add(phrase(10, 11, "Two."))
        #expect(joiner.closed(now: 12).map(\.text) == ["One.", "Two."])
    }

    @Test func aQuestionInALongTalkDoesNotWaitForItsEnd() {
        var joiner = UtteranceJoiner()
        joiner.add(phrase(0, 2, "We have a dome."))
        joiner.speechBegan(.them, at: 2.4)
        // The next one begins before the words of this one are known.
        joiner.speechBegan(.them, at: 5)
        joiner.add(phrase(2.4, 4.6, "How would you cool it?"))
        #expect(joiner.closed(now: 5.4).map(\.text) == ["We have a dome. How would you cool it?"])
        joiner.add(phrase(5, 8, "Because we tried."))
        joiner.speechBegan(.them, at: 8.3)
        joiner.quiet(.them)
        #expect(joiner.closed(now: 8.8).map(\.text) == ["Because we tried."] && joiner.nextDeadline == nil)
        // Its words come when the next one speaks already.
        joiner.speechBegan(.them, at: 9.3)
        joiner.speechBegan(.them, at: 12)
        joiner.add(phrase(9.3, 11.5, "And who pays?"))
        #expect(joiner.closed(now: 12.1).map(\.text) == ["And who pays?"])
    }
}

private func next(_ queue: inout GateQueue, _ now: Double) throws -> GateRequest {
    let request = queue.next(now: now)
    return try #require(request)
}

struct GateTests {
    @Test func mostOfATalkNeedsNoModel() {
        #expect(["да?", "Ну да, понятно.", "OK, right?", "м"].allSatisfy { QuestionCue.verdict($0) == .filler })
        #expect(["А CTO кто?", "Расскажите про купол", "Walk me through the launch"].allSatisfy { QuestionCue.verdict($0) == .candidate })
        #expect(QuestionCue.verdict("И второй купол тоже") == .context && QuestionCue.verdict("И второй купол тоже", isReply: true) == .candidate)
    }

    @Test func aVerdictIsFoundInWhateverStandsAroundIt() {
        let text = "Here {it} is:\n```json\n{\"q\":true,\"question\":\"Who is the {CTO}?\",\"terms\":[\"CTO\",\" \"],\"kind\":\"notes\"}\n``` done }"
        #expect(GateVerdict(text) == .question(GateQuestion(text: "Who is the {CTO}?", terms: ["CTO"], kind: .notes)))
        #expect(GateVerdict(#"{"q":false,"more":true}"#) == .unfinished && GateVerdict(#"{"q":false}"#) == .nothing)
        #expect(GateVerdict("I cannot") == nil && GateVerdict(#"{"q":true}"#) == nil)
    }

    @Test func halfAQuestionWaitsForItsOtherHalf() throws {
        for isLate in [false, true] {
            var queue = GateQueue()
            queue.add(said(0, 3, "How would you choose between"))
            let first = try next(&queue, 3.7)
            // The rest may come before the answer and after it.
            if !isLate { queue.add(said(4, 5, "glass and steel")) }
            #expect(queue.answered(first.id, .unfinished, mode: .interview, now: 4.4) == nil)
            if isLate { queue.add(said(4, 5, "glass and steel")) }
            #expect(queue.next(now: 6)?.utterance == "How would you choose between glass and steel")
        }
    }

    @Test func whenThereIsTooMuchTheLeastLikelyOneGoes() throws {
        var queue = GateQueue()
        queue.add(said(0, 1, "What is the dome made of?"))
        let first = try next(&queue, 1)
        queue.add(said(2, 3, "My own words here", .me))
        #expect(queue.add(said(4, 5, "the second one")) == nil)
        #expect(queue.add(said(6, 7, "Who pays for the dome?")) == nil && queue.add(said(8, 9, "When is the launch?")) == nil)
        #expect(queue.next(now: 9) == nil)
        // Too late an answer to an obvious question: it goes on by itself.
        #expect(queue.answered(first.id, nil, mode: .work, now: 10)?.terms == ["dome", "made"])
        let second = try next(&queue, 10)
        #expect(second.utterance == "Who pays for the dome?" && second.previous == "What is the dome made of?")
        #expect(second.context.map(\.text) == ["What is the dome made of?", "My own words here", "the second one"])
    }

    @Test func theEchoOfTheOthersIsNotTheOwner() throws {
        var queue = GateQueue()
        queue.add(said(0, 4, "the dome of the base is late again", .me))
        queue.add(said(0, 4, "The dome of the base is late again."))
        queue.add(said(5, 6, "Why is it late?"))
        let request = try next(&queue, 7)
        #expect(request.context.map(\.voice) == [.them])
    }
}
