import Foundation
import HintCore

/// A second look with a mind of its own: one Claude Code for one question. It has no tools and only says which words to look
/// for; the pieces come from our index. It is gone when the answer is there.
@MainActor
struct DeepSearch {
    var process: ClaudeProcess
    /// For everything together.
    var patience = Duration.seconds(25)
    var search: @Sendable (String) async -> [NoteHit]

    /// `onFind`: the words of every search. `onBody`: the answer while it is written.
    func run(
        _ request: AnswerRequest, searched: [String], listing: String, onFind: ([String]) -> Void, onBody: @escaping (CardBody) -> Void
    ) async -> ClaudeAnswer {
        // Not in the middle of an answer nobody waits for.
        defer { process.stopNow() }
        return await withTaskCancellationHandler {
            await talk(request, DeepPrompt.message(request, searched: searched, listing: listing), onFind, onBody)
        } onCancel: {
            Task { @MainActor [process] in process.stopNow() }
        }
    }

    private func talk(
        _ request: AnswerRequest, _ first: String, _ onFind: ([String]) -> Void, _ onBody: @escaping (CardBody) -> Void
    ) async -> ClaudeAnswer {
        let end = ContinuousClock.now + patience
        // Whether it really has no tools is only known after a first message. That one says nothing.
        let awake = await process.ask(DeepPrompt.warmUp, patience: .init(words: nil, whole: patience))
        guard case .done = awake else { return Task.isCancelled ? .dropped : ClaudeAnswer(awake) }
        var message = first, notes: [Int: NoteHit] = [:], seen: Set<String> = []
        for turn in 0...DeepPrompt.mostTurns {
            var parser = AnswerParser(length: request.length), text = ""
            let ending = await process.ask(message, patience: .init(words: nil, whole: end - .now)) { piece in
                text += piece
                guard DeepPrompt.isAnswer(text) else { return }
                parser = AnswerParser(length: request.length)
                onBody(parser.feed(text))
            }
            if Task.isCancelled { return .dropped }
            guard case .done(let result) = ending else { return ClaudeAnswer(ending) }
            let words = DeepPrompt.searches(result.text)
            if words.isEmpty {
                parser = AnswerParser(length: request.length)
                parser.feed(result.text)
                parser.finish()
                return .answer(parser, notes: notes)
            }
            if turn == DeepPrompt.mostTurns { break }
            onFind(words)
            var found: [NoteHit] = []
            for word in words {
                for hit in await search(word).prefix(4) where seen.insert("\(hit.file.path):\(hit.chunk.line)").inserted { found.append(hit) }
            }
            // The best of all searches, not all of the first.
            found.sort { $0.score > $1.score }
            let first = notes.count + 1, reply = DeepPrompt.found(Array(found.prefix(6)), first: first, turnsLeft: DeepPrompt.mostTurns - turn - 1)
            for (index, note) in reply.notes.enumerated() { notes[first + index] = note }
            message = reply.text
        }
        // It goes on asking although it was told not to.
        var none = AnswerParser(length: request.length)
        none.feed("NONE")
        none.finish()
        return .answer(none, notes: notes)
    }
}

/// How a question to Claude Code has ended.
enum ClaudeAnswer: Equatable {
    /// The notes by the numbers the answer names. `isNone` of the parser: there is no answer.
    case answer(AnswerParser, notes: [Int: NoteHit])
    case trouble(HintTrouble)
    /// Nobody waits for it any more, or there were too many.
    case dropped

    init(_ ending: ClaudeProcess.Ending) {
        switch ending {
        case .refused(.login): self = .trouble(.needsLogin)
        case .refused(.limit(let until)): self = .trouble(.limit(until: until))
        default: self = .trouble(.silent)
        }
    }
}
