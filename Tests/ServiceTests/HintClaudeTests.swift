import Foundation
import HintCore
import IthildinKit
import Testing
@testable import Ithildin

private let live = ProcessInfo.processInfo.environment["ITHILDIN_HINTS"]

private func request(_ question: String, _ notes: [NoteHit] = []) -> AnswerRequest {
    AnswerRequest(question: question, mode: .work, length: .normal, notes: notes)
}

private func note(_ text: String, line: Int = 1) -> NoteHit {
    NoteHit(file: NoteFile(path: "/moon/dome.md", root: "/moon", modified: Date()), chunk: NoteChunk(headings: [], line: line, text: text))
}

@MainActor
struct HintClaudeTests {
    @Test(.timeLimit(.minutes(1))) func anAnswerComesAndAFreshProcessTakesOver() async throws {
        let claude = try FakeClaude(answer: #"case "$line" in *utterance*) say '{\"q\":true,\"question\":\"Who?\",\"terms\":[\"dome\"],\"kind\":\"notes\"}';; *) say 'L: Glass\nS: 1';; esac"#)
        var limits = ClaudePool.Limits()
        // The whole suite runs beside it.
        (limits.answerTurns, limits.gate) = (1, .seconds(20))
        let pool = ClaudePool(limits: limits)
        pool.start(claude.binary)
        // Asked before anything is awake.
        let verdict = await pool.judge(#"{"utterance":"Who?"}"#)
        #expect(verdict == .question(GateQuestion(text: "Who?", terms: ["dome"], kind: .notes)))
        var leads: [String] = []
        let answer = await pool.answer(request("What of?", [note("The dome is glass")]), isOwn: false) { leads.append($0.lead) }
        guard case .answer(let parser, let notes) = answer else { return #expect(Bool(false), "\(answer)") }
        #expect(parser.body.lead == "Glass" && leads == ["Glass"] && parser.sources.compactMap { notes[$0] }.count == 1)
        try await until { claude.lines("starts").count == 8 && pool.isWarm }
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func theOneThatHasReadLessIsAsked() async throws {
        let claude = try FakeClaude(answer: #"say "L: $$""#)
        let pool = ClaudePool()
        var awake = 0
        pool.onUsage = { role, _ in if role == .answer { awake += 1 } }
        pool.start(claude.binary)
        try await until { awake == 2 && pool.isWarm }
        var leads: Set<String> = []
        for _ in 0..<2 {
            guard case .answer(let parser, _) = await pool.answer(request("Who?"), isOwn: true, onBody: { _ in }) else { return #expect(Bool(false)) }
            leads.insert(parser.body.lead)
        }
        #expect(leads.count == 2)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aSilentProcessIsReplacedAndAskedOnceMore() async throws {
        let claude = try FakeClaude(answer: #"if mkdir "$here/once" 2>/dev/null; then sleep 30; else say 'L: Late'; fi"#)
        var limits = ClaudePool.Limits()
        limits.firstWords = .milliseconds(300)
        let pool = ClaudePool(limits: limits)
        pool.start(claude.binary)
        let answer = await pool.answer(request("When?"), isOwn: true) { _ in }
        guard case .answer(let parser, _) = answer else { return #expect(Bool(false), "\(answer)") }
        #expect(parser.body.lead == "Late" && claude.lines("heard").count == 2)
        try await until { claude.lines("starts").count == 8 && pool.trouble == nil }
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func withoutALoginNothingIsStartedAgain() async throws {
        let claude = try FakeClaude(answer: "refuse 401")
        let pool = ClaudePool()
        pool.start(claude.binary)
        #expect(await pool.answer(request("When?"), isOwn: true) { _ in } == .trouble(.needsLogin))
        #expect(await pool.answer(request("When?"), isOwn: true) { _ in } == .trouble(.needsLogin) && pool.trouble == .needsLogin)
        #expect(await pool.judge("{}") == nil && claude.lines("starts").count <= 7 && claude.lines("heard").count == 1)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aLimitIsTriedAgainOnlyWhenItIsOver() async throws {
        let claude = try FakeClaude(answer: #"if mkdir "$here/once" 2>/dev/null; then refuse 429; else say 'L: Again'; fi"#)
        let time = Shared(Date())
        let pool = ClaudePool(now: { time.value })
        pool.start(claude.binary)
        for _ in 0..<2 { #expect(await pool.answer(request("When?"), isOwn: true) { _ in } == .trouble(.limit(until: nil))) }
        #expect(claude.lines("heard").count == 1)
        time.value += 301
        guard case .answer = await pool.answer(request("When?"), isOwn: true, onBody: { _ in }) else { return #expect(Bool(false)) }
        #expect(pool.trouble == nil)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aMapThatComesLateIsStillTold() async throws {
        let claude = try FakeClaude(answer: #"echo $$ >> "$here/by"; say -"#), pool = ClaudePool()
        var awake = 0
        pool.onUsage = { role, _ in if role == .direct { awake += 1 } }
        pool.start(claude.binary)
        try await until { awake == 3 && pool.isDirectFree() }
        var queue = GateQueue()
        queue.add(Utterance(voice: .them, start: 0, end: 1, text: "What about the dome?"))
        let next = queue.next(now: 1), heard = try #require(next)
        let maps = ["", "", "", "", "moon", "moon", "moon/TASKS.md", "moon/TASKS.md"]
        for map in maps {
            _ = await pool.direct(DirectRequest(heard, mode: .work, length: .normal, map: map), onHead: { _ in }, onBody: { _ in })
        }
        // Each process gets each map once, also when it has worked without one before.
        var known: [String: String] = [:]
        let expected = zip(maps, claude.lines("by")).map { map, process in
            defer { known[process] = map }
            return !map.isEmpty && known[process] != map
        }
        #expect(claude.lines("heard").map { $0.contains("<map>") } == expected && expected[4] && expected[6] && known.count < maps.count)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aLimitEndsTheTopicsAndNotTheAnswers() async throws { try await refusedTopics(429) }
    @Test(.timeLimit(.minutes(1))) func aLoginRefusedToTheTopicsDoesNotStopTheAnswers() async throws { try await refusedTopics(401) }

    private func refusedTopics(_ code: Int) async throws {
        let claude = try FakeClaude(answer: #"case "$line" in *"<said>"*) refuse \#(code);; *) say 'L: Glass';; esac"#)
        let pool = ClaudePool()
        pool.start(claude.binary)
        pool.setTopics(true)
        try await until { pool.isTopicFree() && pool.isWarm }
        let topic = TopicRequest(reason: .choice, said: [Utterance(voice: .them, start: 0, end: 1, text: "Glass or steel")])
        #expect(await pool.topic(topic, length: .normal) == nil && !pool.isTopicFree() && pool.trouble == nil)
        guard case .answer = await pool.answer(request("What of?"), isOwn: true, onBody: { _ in }) else { return #expect(Bool(false)) }
        // Wanted anew in the next meeting: the limit is still there.
        pool.setTopics(false)
        pool.setTopics(true)
        #expect(!pool.isTopicFree() && claude.lines("heard").count == 2)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func anOldClaudeIsNotUsed() async throws {
        let claude = try FakeClaude(answer: "say NONE", version: "2.1.99")
        // On a busy Mac a script needs seconds to begin. One that is too slow would count as new enough.
        var limits = ClaudePool.Limits()
        limits.version = .seconds(60)
        let pool = ClaudePool(limits: limits)
        pool.start(claude.binary)
        try await until(within: 40) { pool.trouble == .oldClaude }
        #expect(!pool.isOn)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aDeepSearchAsksForWordsAndGetsPieces() async throws {
        let claude = try FakeClaude(answer: #"case "$line" in *"<question>"*) say 'FIND: glass\nFIND: dome';; *"[2] "*) say 'L: On Friday\nS: 2';; *) say NONE;; esac"#)
        let pool = ClaudePool(), asked = Shared<[String]>([])
        pool.start(claude.binary)
        var finds: [[String]] = []
        let answer = await pool.lookDeeper(request("When?"), searched: ["window"], listing: "moon/dome.md\n", search: { word in
            asked.edit { $0.append(word) }
            // Found twice, given once.
            return [note("Glass comes"), note("on Friday", line: 9)]
        }, onFind: { finds.append($0) }, onBody: { _ in })
        guard case .answer(let parser, let notes) = answer else { return #expect(Bool(false), "\(answer)") }
        #expect(finds == [["glass", "dome"]] && asked.value == ["glass", "dome"] && notes.count == 2)
        #expect(parser.body.lead == "On Friday" && notes[parser.sources[0]]?.chunk.line == 9)
        #expect(claude.lines("heard").first?.contains("window") == true)
        try await claude.end(pool)
    }

    @Test(.timeLimit(.minutes(1))) func aDeepSearchEndsAfterTwoTurns() async throws {
        let claude = try FakeClaude(answer: "say 'FIND: more'")
        let pool = ClaudePool()
        pool.start(claude.binary)
        var turns = 0
        let answer = await pool.lookDeeper(request("When?"), searched: [], listing: "", search: { _ in [] }, onFind: { _ in turns += 1 }, onBody: { _ in })
        guard case .answer(let parser, _) = answer else { return #expect(Bool(false), "\(answer)") }
        #expect(parser.isNone && parser.body.isEmpty && turns == 2 && claude.lines("heard").count == 3)
        try await claude.end(pool)
    }

    /// With the real Claude Code, by hand only, because it uses up the limit of the subscription:
    ///
    ///     ITHILDIN_HINTS=<folder with notes> ITHILDIN_HINTS_ASK="one question|another" swift test --filter HintClaudeTests
    @Test(.enabled(if: live != nil), .timeLimit(.minutes(2))) func theRealOneAnswers() async throws {
        let environment = ProcessInfo.processInfo.environment, folder = try #require(live), home = try temporaryFolder(), clock = ContinuousClock()
        let binary = try #require(ClaudeBinary(home: homeFolder(home), environment: environment, userHome: FileManager.default.homeDirectoryForCurrentUser))
        let pool = ClaudePool(), indexer = HintIndexer()
        let start = clock.now
        indexer.start(.init(places: [.init(path: folder, isMain: true)]))
        pool.start(binary)
        try await until { pool.isWarm || pool.trouble != nil }
        let ours = ClaudeProcess.running
        print("LIVE awake in", clock.now - start, "trouble", pool.trouble as Any, "processes", ours.sorted())
        var joiner = UtteranceJoiner(), queue = GateQueue()
        for (index, text) in (environment["ITHILDIN_HINTS_ASK"] ?? "").split(separator: "|").enumerated() {
            let at = Double(index) * 10
            joiner.add(HeardPhrase(voice: .them, start: at, end: at + 3, text: String(text)))
            joiner.closed(now: at + 4).forEach { queue.add($0) }
            guard let asked = queue.next(now: at + 4) else { continue }
            let began = clock.now, verdict = await pool.judge(GatePrompt.message(asked, mode: .work))
            print("LIVE", text, "=>", verdict as Any, clock.now - began)
            guard let question = queue.answered(asked.id, verdict, mode: .work, now: at + 5) else { continue }
            let found = await indexer.search(for: question)
            let route = HintRoute.first(question, mode: .work, found: found, searchesDeeper: true)
            print("LIVE", route, found.coverage, found.hits.map { "\($0.file.shownPath):\($0.chunk.line)" })
            let request = AnswerRequest(question: question.text, mode: .work, length: .normal, notes: found.isHit ? found.hits : [])
            let sent = clock.now
            var first: Duration?
            var answer = ClaudeAnswer.dropped
            if case .answer = route { answer = await pool.answer(request, isOwn: false) { _ in first = first ?? clock.now - sent } }
            if case .deeper = route {
                answer = await pool.lookDeeper(
                    request, searched: question.terms, listing: await indexer.listing(), search: { await indexer.search([$0]).hits },
                    onFind: { print("LIVE looks for", $0, clock.now - sent) }, onBody: { _ in first = first ?? clock.now - sent }
                )
            }
            guard case .answer(let parser, let notes) = answer else {
                print("LIVE", answer)
                continue
            }
            print("LIVE first words", first as Any, "all", clock.now - sent, "none", parser.isNone, parser.body)
            print("LIVE source", SourceLine.text(parser, notes: notes, isRussian: true, now: Date()))
        }
        pool.stop()
        indexer.stop()
        try await until { ClaudeProcess.running.isEmpty }
        #expect(ours.allSatisfy { kill($0, 0) != 0 })
        try FileManager.default.removeItem(at: home)
    }
}
