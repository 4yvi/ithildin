import Foundation
@testable import HintCore
import Testing

private let now = Date(timeIntervalSince1970: 1_790_000_000)

struct DirectTests {
    private func head(_ text: String) -> DirectParser.Head? {
        var parser = DirectParser()
        parser.feed(text)
        parser.finish()
        return parser.head
    }

    @Test func theFirstLineDecidesOnceItIsWhole() {
        var parser = DirectParser()
        ["\nQ: What is a mu", "tex?"].forEach { parser.feed($0) }
        #expect(parser.head == nil)
        parser.feed("\nL: A lock")
        parser.feed(" for one")
        guard case .answer(let question) = parser.head else { return #expect(Bool(false)) }
        #expect(question.text == "What is a mutex?" && question.kind == .notes && parser.rest == "L: A lock for one")
        #expect(head("-") == .nothing && head("+\n") == .unfinished)
        guard case .answer(let whole) = head("Q+: Glass or steel for the dome?\n"), case .look(let more) = head("F+: Who pays? | dome") else { return #expect(Bool(false)) }
        #expect(whole.isExplained && whole.text == "Glass or steel for the dome?" && more.isExplained && more.terms == ["dome"])
        for wrong in ["", "NONE", "L: Glass\nS: general", "- not a question", "Q: ?", "Well, Q: Who?"] { #expect(head(wrong) == .unknown, "\(wrong)") }
    }

    @Test func whatIsNotKnownIsLookedForInTheNotes() {
        var wanted = GateQuestion(text: "Who pays for the dome?", terms: ["dome", "budget"], kind: .notes)
        wanted.guessesNames = true
        #expect(head("F: Who pays for the dome? | dome, budget") == .look(wanted))
        // One of common knowledge needs none, at work either.
        let question = GateQuestion(text: "What is a mutex?", terms: ["mutex"], kind: .general)
        #expect(HintRoute.first(question, mode: .work, found: NoteSearch(), searchesDeeper: true) == .answer(withNotes: false))
    }

    @Test func aQuestionBySoundIsOneWithoutItsMark() {
        var joiner = UtteranceJoiner(), queue = GateQueue()
        joiner.add(HeardPhrase(voice: .them, start: 0, end: 2, text: "The glass of the dome is late.", asked: 2))
        let said = joiner.closed(now: 2)
        #expect(said.count == 1 && queue.add(said[0]) == nil && queue.next(now: 2)?.isAsked == true)
        // Not one that has only been said before it.
        joiner.add(HeardPhrase(voice: .them, start: 10, end: 12, text: "Is it late? It is", asked: 11))
        #expect(joiner.closed(now: 12).map(\.endsAsQuestion) == [true] && joiner.open(.them)?.endsAsQuestion == false)
    }

    @Test func aMarkThatComesLaterBelongsToItsOwnPhrase() {
        var joiner = UtteranceJoiner(), queue = GateQueue()
        joiner.add(HeardPhrase(voice: .them, start: 0, end: 2, text: "The glass of the dome is late."))
        joiner.add(HeardPhrase(voice: .them, start: 2.2, end: 4, text: "Well, I do not know."))
        // Neither of them.
        let other = joiner.asked(.them, at: 3)
        #expect(!other && joiner.closed(now: 4).isEmpty)
        let isNew = joiner.asked(.them, at: 1.8), said = joiner.closed(now: 4)
        #expect(isNew && said.map(\.text) == ["The glass of the dome is late."] && said[0].isAsked && said[0].end == 2 && joiner.open(.them)?.text == "Well, I do not know.")
        // Not even worth asking about, until the mark comes. After that it is too late.
        #expect(queue.add(Utterance(voice: .them, start: 5, end: 7, text: "The captain is on Mars.")) == .context && queue.next(now: 8) == nil)
        let isLate = queue.asked(at: 6.8, now: 8), asked = queue.next(now: 8), again = queue.asked(at: 6.8, now: 8)
        #expect(isLate && asked?.isAsked == true && !again)
    }

    @Test func notesAboutSomethingElseAreNoFind() {
        var index = NoteIndex()
        let file = NoteFile(path: "/notes/dome.md", root: "/notes", modified: now)
        index.replace(file: file, chunks: [NoteChunk(headings: [], line: 1, text: "The glass of the dome arrives on Friday")])
        func isHit(_ question: String) -> Bool { index.search(index.rarest(DirectRequest.words(question)), now: now).isHit }
        #expect(isHit("Well, that is that. When does the glass arrive?") && !isHit("When does the captain of the rocket arrive on Mars?"))
    }

    @Test func whatTheOwnerHasClosedDoesNotComeAgain() {
        var deck = CardDeck(life: 60)
        let id = deck.add("When does the glass arrive?", isOwn: false, now: now)
        deck.close(id, now: now + 10)
        #expect(deck.repeated("So when does the glass arrive?", now: now + 125) == id && deck.repeated("When does the glass arrive?", now: now + 131) == nil)
        let other = deck.add("Who pays for the dome?", isOwn: false, now: now)
        deck.close(other, now: now)
        #expect(deck.repeated("Who pays for the dome?", isAsked: true, now: now + 1) == nil)
    }

    @Test func anEarlyAnswerIsOnlyForTheSameQuestion() {
        var joiner = UtteranceJoiner(), queue = GateQueue()
        joiner.add(HeardPhrase(voice: .them, start: 0, end: 2, text: "So the dome is new."))
        func early(_ text: String) -> GateRequest? {
            queue.foresee(joiner.foresee(HeardPhrase(voice: .them, start: 2, end: 4, text: text, asked: 4), now: 4), now: 4)
        }
        guard let draft = early("When do the domes arrive"), let longer = early("When do the domes arrive on Mars?"), let other = early("When do the captains arrive?") else {
            return #expect(Bool(false))
        }
        // Nothing has happened to either of them.
        #expect(joiner.open(.them)?.text == "So the dome is new." && !queue.isAsking)
        joiner.add(HeardPhrase(voice: .them, start: 2, end: 4.1, text: "When do the dome arrive?"))
        joiner.closed(now: 4.1).forEach { queue.add($0) }
        guard var asked = queue.next(now: 4.1) else { return #expect(Bool(false)) }
        #expect(asked.isAnswered(by: draft) && !asked.isAnswered(by: longer) && !asked.isAnswered(by: other))
        // Another question has been answered since.
        asked.previous = "When does the glass arrive?"
        #expect(!asked.isAnswered(by: draft))
    }
}
