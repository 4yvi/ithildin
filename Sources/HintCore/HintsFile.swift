import Foundation

/// The text of `hints.md` beside a recording: what was asked and what the cards said.
public struct HintsFile: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// Seconds since the beginning of the recording.
        public var time: Double
        public var question: String
        public var isOwn: Bool
        /// Not a question: a subject of the talk.
        public var isTopic: Bool
        public var body: CardBody
        public var status: CardStatus

        public init(time: Double, question: String, isOwn: Bool, isTopic: Bool = false, body: CardBody, status: CardStatus) {
            self.time = time
            self.question = question
            self.isOwn = isOwn
            self.isTopic = isTopic
            self.body = body
            self.status = status
        }
    }

    public static let name = "hints.md"

    public var entries: [Entry] = []

    public init() {}

    /// The whole file. Written anew after every card.
    public func text(isRussian: Bool) -> String {
        func say(_ english: String, _ russian: String) -> String { isRussian ? russian : english }
        let parts = entries.map { entry in
            let seconds = max(Int(entry.time), 0), who = entry.isTopic ? say("Topic", "Тема") : entry.isOwn ? say("Me", "Я") : say("Others", "Собеседники")
            var lines = ["## [\(seconds / 60 < 10 ? "0" : "")\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60)] \(who): \(line(entry.question))", ""]
            switch entry.status {
            case .none: if entry.body.isEmpty { lines.append(say("No answer in the notes.", "В заметках ответа нет.")) }
            case .limit: lines.append(say("No answer: the limit of Claude is used up.", "Ответа нет: лимит Claude кончился."))
            case .waiting, .writing, .trouble: if entry.body.isEmpty { lines.append(say("No answer.", "Ответа нет.")) }
            case .done: break
            }
            if !entry.body.lead.isEmpty { lines.append(line(entry.body.lead)) }
            lines += entry.body.points.map { "- " + line($0) }
            if !entry.body.example.isEmpty { lines.append(say("Example: ", "Пример: ") + line(entry.body.example)) }
            if !entry.body.source.isEmpty { lines += ["", say("Source: ", "Источник: ") + line(entry.body.source)] }
            if entry.status == .none && !entry.body.isEmpty { lines += ["", say("No exact answer, this is the closest.", "Точного ответа нет, это ближайшее.")] }
            return lines.joined(separator: "\n")
        }
        return (["# " + say("Hints", "Подсказки")] + parts).joined(separator: "\n\n") + "\n"
    }

    private func line(_ text: String) -> String { text.split(whereSeparator: \.isNewline).joined(separator: " ") }
}
