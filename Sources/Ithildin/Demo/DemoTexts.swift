import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// The made-up texts of the made-up recordings. No file is read and no program is opened.
extension DemoWorld {
    func facts(of id: String) async -> RecordingFacts? {
        guard let row = recent.first(where: { $0.id == id }) else { return nil }
        return RecordingFacts(
            title: row.title, startedAt: row.startedAt, minutes: row.minutes, tracks: scene.hasNoSound ? [] : [.me, .others],
            isSoundDeleted: scene.hasNoSound,
            versions: row.hasTranscript
                ? [TranscriptVersion(model: .whisper, isFirst: true)] + (scene.versions + (scene.another == .done ? [.apple] : [])).map { TranscriptVersion(model: $0, isFirst: false) } : [],
            soundGap: scene.hasNoSound ? .deleted : nil
        )
    }

    func read(_ text: RecordingText, by model: SpeechModel?, of id: String, limit: Int) async -> RecordingContent {
        guard let row = recent.first(where: { $0.id == id }), text == .summary ? row.hasSummary : row.hasTranscript else { return .nothing }
        return .text(text == .summary ? summary(row) : transcript(row, by: model ?? .whisper), isWhole: true)
    }

    func play(_ side: Speaker, of id: String) -> Bool { true }
    func showInFinder(_ id: String, _ text: RecordingText, by model: SpeechModel?) {}

    private var lang: Lang { isRussian ? .ru : .en }

    private func summary(_ row: RecordingRow) -> String {
        "# \(Phrase.summary(lang)): \(row.title ?? Phrase.callWithoutAnEvent(lang))\n\n\(isRussian ? Self.russianSummary : Self.englishSummary)\n\n---\n"
            + "*\(Phrase.writtenByModel(lang)) \(ModelCatalog.summarizer.id)*\n"
    }

    /// Put together as a real one is.
    private func transcript(_ row: RecordingRow, by model: SpeechModel) -> String {
        let talk = isRussian ? Self.russianTalk : Self.englishTalk
        let segments = talk.enumerated().map { index, text in
            TranscriptSegment(start: Double(4 + index * 19), end: Double(16 + index * 19), text: text, speaker: index % 2 == 0 ? .others : .me)
        }
        let header = TranscriptHeader(
            title: "\(Phrase.transcript(lang)): \(row.title ?? Phrase.callWithoutAnEvent(lang))", startedAt: row.startedAt,
            duration: Double(row.minutes * 60), language: isRussian ? "ru" : "en",
            model: model == .whisper ? ModelCatalog.whisper.id : model == .apple ? AppleSpeech.id : model.rawValue,
            meLabel: Phrase.me(lang), othersLabel: Phrase.others(lang)
        )
        return TranscriptMerger.markdown(segments, header: header, timeZone: .gmt)
    }

    private static let englishSummary = """
    ## In short
    The new sync goes out on **January 14**. The old one stays switched on for two weeks, so that there is a way back.

    ## Discussed
    - How the queue behaves when the network is lost
      - events wait on the disk, not in memory
      - after a restart they go in the *same* order
    - Whether the moon base needs its own server (?)

    ## Decisions
    1. The queue moves to its own process.
    2. The flag `sync.v2` is switched on for ten percent first.

    ## Tasks
    - [ ] Measure the queue with 10,000 events: Mira, by Tuesday
    - [ ] Write down the way back: me
    - [x] Send the diagram to everybody

    ## Open questions
    - Who looks at the errors on the weekend?
    """

    private static let russianSummary = """
    ## Кратко
    Новая синхронизация выходит **14 января**. Старая остаётся включённой ещё две недели, чтобы можно было вернуться.

    ## Обсуждали
    - Как ведёт себя очередь, когда пропала сеть
      - события ждут на диске, а не в памяти
      - после перезапуска уходят в *том же* порядке
    - Нужен ли лунной базе свой сервер (?)

    ## Решения и договорённости
    1. Очередь переезжает в отдельный процесс.
    2. Флаг `sync.v2` сначала включаем для десяти процентов.

    ## Задачи
    - [ ] Измерить очередь на 10 000 событий: Мира, до вторника
    - [ ] Описать путь назад: я
    - [x] Разослать схему всем участникам

    ## Открытые вопросы
    - Кто смотрит на ошибки в выходные?
    """

    private static let englishTalk = [
        "Good morning. Let's begin with the queue, everything else depends on it.",
        "I have moved it into a process of its own. When the network is lost, events wait on the disk.",
        "And after a restart, do they go in the same order?",
        "Yes, every event has a number. I have tried it with a thousand of them, ten thousand is still to be measured.",
        "Mira can do that by Tuesday. What about the date, is January 14 still real?",
        "It is, if we switch the flag on for ten percent first and keep the old sync for two weeks.",
        "Agreed. Then somebody has to write down how we go back.",
        "I will do that today and send it to everybody together with the diagram."
    ]

    private static let russianTalk = [
        "Доброе утро. Давайте начнём с очереди, от неё зависит всё остальное.",
        "Я вынес её в отдельный процесс. Когда пропадает сеть, события ждут на диске.",
        "А после перезапуска они уходят в том же порядке?",
        "Да, у каждого события есть номер. На тысяче я проверил, десять тысяч ещё нужно измерить.",
        "Мира сможет до вторника. Что с датой, 14 января ещё реально?",
        "Реально, если сначала включить флаг для десяти процентов и на две недели оставить старую синхронизацию.",
        "Договорились. Тогда кому-то нужно описать, как мы возвращаемся назад.",
        "Сделаю сегодня и разошлю всем вместе со схемой."
    ]
}
