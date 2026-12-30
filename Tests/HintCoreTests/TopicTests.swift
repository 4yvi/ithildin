import Foundation
@testable import HintCore
import Testing

private func said(_ start: Double, _ end: Double, _ text: String, _ voice: Voice = .them) -> Utterance { Utterance(voice: voice, start: start, end: end, text: text) }

private func found(_ score: Double, words: Int = 2) -> NoteSearch {
    let file = NoteFile(path: "/moon/dome.md", root: "/moon", modified: Date(timeIntervalSince1970: 1_790_000_000))
    return NoteSearch(hits: [NoteHit(file: file, chunk: NoteChunk(headings: [], line: 1, text: "The dome is glass"), score: score, found: words)], asked: 3)
}

struct TopicTests {
    @Test func thereHasToBeAReasonAndAPause() {
        var watch = TopicWatch()
        watch.add(said(0, 5, "The dome of the base needs glass"), now: 5)
        guard let look = watch.look(now: 5, isBusy: false) else { return #expect(Bool(false)) }
        #expect(look.words.contains("dome") && !look.isChoice && watch.look(now: 5, isBusy: false) == nil)
        // Notes with one word of it, or with little to do with it.
        for weak in [found(30, words: 1), found(10), NoteSearch()] { #expect(watch.request(look, weak, now: 5) == nil) }
        #expect(watch.request(look, found(23), now: 5)?.reason == .notes)
        // Too soon after it, but not forgotten.
        watch.add(said(10, 15, "Glass or steel for the dome"), now: 15)
        #expect(watch.look(now: 15, isBusy: false) == nil && watch.look(now: 21, isBusy: true) == nil)
        guard let choice = watch.look(now: 21, isBusy: false), let request = watch.request(choice, NoteSearch(), now: 21) else { return #expect(Bool(false)) }
        #expect(request.reason == .choice && request.said.count == 2)
        watch.showed("the dome", "Glass is lighter", now: 23)
        watch.add(said(50, 55, "Which option is better"), now: 55)
        #expect(watch.look(now: 55, isBusy: false) == nil)
        let later = watch.look(now: 63, isBusy: false)
        #expect(later.flatMap { watch.request($0, NoteSearch(), now: 63) }?.shown == ["the dome: Glass is lighter"])
        // What is past needs no hint.
        watch.add(said(90, 95, "Glass or steel"), now: 95)
        #expect(watch.look(now: 111, isBusy: false) == nil)
    }

    @Test func theOwnerIsContextAndAnEchoIsNothing() {
        var watch = TopicWatch()
        watch.add(said(0, 3, "Glass or steel for the dome", .me), now: 3)
        watch.release(now: 5)
        #expect(watch.look(now: 5, isBusy: false) == nil)
        watch.hear(HeardPhrase(voice: .them, start: 6, end: 9, text: "The captain wants the better glass"))
        watch.add(said(6, 9, "the captain wants a better glass", .me), now: 9)
        watch.add(said(6, 9, "The captain wants the better glass"), now: 9.5)
        // Too short to tell whose it is.
        watch.add(said(7, 8, "on it", .me), now: 9.5)
        watch.release(now: 12)
        let look = watch.look(now: 12, isBusy: false)
        #expect(look?.isChoice == true)
        #expect(look.flatMap { watch.request($0, NoteSearch(), now: 12) }?.said.map(\.voice) == [.me, .them])
    }

    @Test func aQuestionWithItsOwnCardIsNoReason() {
        var watch = TopicWatch()
        watch.add(said(0, 5, "Glass or steel for the dome?"), now: 5)
        watch.opened(questionAt: 5)
        #expect(watch.look(now: 5, isBusy: false) == nil)
        watch.answered("Glass or steel?", "", now: 7)
        // The next one is, after a moment, and neither by the words of the question nor by a choice of the owner.
        watch.add(said(8, 10, "The captain wants a harbour"), now: 10)
        watch.add(said(10.5, 11, "A harbour or a bridge, the harbour is better", .me), now: 11)
        watch.release(now: 14)
        #expect(watch.look(now: 14, isBusy: false) == nil)
        guard let look = watch.look(now: 17, isBusy: false) else { return #expect(Bool(false)) }
        #expect(!look.isChoice && look.words.contains("harbour") && look.words.contains("bridge") && !look.words.contains("steel"))
        #expect(watch.request(look, found(23), now: 17)?.shown == ["Glass or steel?: asked, and there is nothing about it in the notes"])
    }

    @Test func onlyAWholeHintInItsFormIsOne() {
        func read(_ text: String) -> TopicHint.Ending { TopicHint.read(text, known: [3, 4]) }
        #expect(read("T: N, launch of the base\nL: It waits for the glass [3]\n- Friday\nS: 3, 9") == .hint(TopicHint(
            subject: "launch of the base", body: CardBody(lead: "It waits for the glass", points: ["Friday"]), sources: [3], isGeneral: false
        )))
        guard case .hint(let general) = read("T: G, glass or steel\nL: Glass\nS: general, 4") else { return #expect(Bool(false)) }
        #expect(general.isGeneral && general.sources == [4] && read(" - \n") == .nothing)
        let wrong = ["", "T: N, base\nL: It waits\nS: 9", "T: N, base\nL: It waits\nS: general", "T: N, base\nL: It waits", "T: G, base\nIt waits\nS: general", "Well\nT: G, base\nL: It waits\nS: general", "- not worth it"]
        for text in wrong { #expect(read(text) == .malformed, "\(text)") }
    }

    @Test func inAFewNotesAWordCanBeRareToo() {
        var index = NoteIndex()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        for (number, text) in ["the dome is glass", "the glass of the captain", "glass everywhere"].enumerated() {
            index.replace(file: NoteFile(path: "/moon/\(number).md", root: "/moon", modified: now), chunks: [NoteChunk(headings: [], line: 1, text: text)])
        }
        let topic = index.search(forRareOf: ["glass", "dome"], now: now)
        #expect(topic.asked == 1 && topic.hits.map(\.file.name) == ["0.md"])
    }

    @Test func onlyRareWordsLeadToATopic() {
        var index = NoteIndex()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        for number in 0..<130 {
            let text = "The status of the week number\(number)" + (number < 2 ? " postgresql and kafka" : "")
            index.replace(file: NoteFile(path: "/moon/\(number).md", root: "/moon", modified: now), chunks: [NoteChunk(headings: [], line: 1, text: text)])
        }
        let topic = index.search(forRareOf: ["status", "week", "постгрес", "кафка", "венера"], now: now)
        #expect(topic.asked == 2 && Set(topic.hits.map(\.file.name)) == ["0.md", "1.md"] && topic.hits.allSatisfy { $0.found == 2 })
    }
}
