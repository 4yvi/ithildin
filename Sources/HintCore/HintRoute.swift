/// Which way a question goes.
public enum HintRoute: Equatable, Sendable {
    /// To the model that answers. `withNotes`: together with what was found, otherwise from common knowledge.
    case answer(withNotes: Bool)
    /// Nothing at hand: ask the one that looks for itself.
    case deeper
    case nothing

    public static func first(_ question: GateQuestion, mode: HintMode, found: NoteSearch, searchesDeeper: Bool) -> HintRoute {
        if found.isHit { return .answer(withNotes: true) }
        if question.kind == .general { return .answer(withNotes: false) }
        return searchesDeeper ? .deeper : .nothing
    }

    /// After an answer that there is none.
    public static func afterNone(_ question: GateQuestion, mode: HintMode, isOwn: Bool, searchesDeeper: Bool) -> HintRoute {
        searchesDeeper && (isOwn || mode == .work || question.kind == .notes) ? .deeper : .nothing
    }
}
