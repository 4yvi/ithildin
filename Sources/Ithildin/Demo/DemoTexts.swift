import Foundation
import HintCore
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

// MARK: - Hints

extension CardBody {
    /// As much of it as the owner wants to read.
    func cut(to length: HintLength) -> CardBody {
        var body = self
        if length == .short { body.points = Array(points.prefix(1)) }
        if length != .detailed { body.example = "" }
        return body
    }
}

/// Made-up questions and answers. One of them is also the sample on the page of the settings.
extension DemoWorld {
    enum HintTopic { case sql, cap, twice, status, who, deep, nothing, limit }

    struct HintSample {
        var question: String
        var body: CardBody
        /// Found only by the longer search.
        var isDeep = false
        var isFound = true
    }

    /// The first question that has a word in common, or an answer that says what the demo knows.
    static func sample(for question: String, isRussian: Bool) -> HintSample {
        let words: [(String, HintTopic)] = [
            ("sql", .sql), ("cap", .cap), ("twice", .twice), ("дважды", .twice), ("who", .who), ("кто ", .who), ("suppliers", .nothing), ("поставщик", .nothing),
            ("when", .deep), ("выкатили", .deep), ("status", .status), ("статус", .status)
        ]
        let text = question.lowercased()
        if let found = words.first(where: { text.contains($0.0) }) { return sample(found.1, isRussian: isRussian) }
        return HintSample(question: question, body: isRussian
            ? CardBody(lead: "Здесь будет ответ Claude.", points: ["Демо знает только примеры: SQL, CAP, двойное списание, статус накладных"], source: "Claude в демо не подключён")
            : CardBody(lead: "The answer of Claude comes here.", points: ["The demo knows only a few: SQL, CAP, charging twice, the status of the invoices"], source: "there is no Claude in the demo"))
    }

    static func sample(_ topic: HintTopic, isRussian: Bool) -> HintSample {
        let isKnown = topic != .nothing && topic != .limit
        let (question, body) = (isRussian ? russianHints : englishHints)[topic] ?? ("", CardBody())
        return HintSample(question: question, body: body, isDeep: topic == .deep || topic == .nothing, isFound: isKnown)
    }

    private static let englishHints: [HintTopic: (String, CardBody)] = [
        .sql: ("How to choose: SQL or NoSQL?", CardBody(
            lead: "SQL by default. NoSQL when the load or the shape of the data is known and SQL cannot cope with it.",
            points: [
                "SQL: relations, transactions, reports and queries nobody knows beforehand",
                "NoSQL: access by key, a flexible schema, a lot of writing, growth to many servers",
                "The price of NoSQL: relations and consistency are left to the code",
                "Often both: Postgres as the base, Redis for the cache, Elastic for search"
            ],
            example: "Example: orders and payments in Postgres, the cart and the sessions in Redis.", source: "common knowledge"
        )),
        .cap: ("What is the CAP theorem?", CardBody(
            lead: "When the network between the nodes breaks, a system keeps either consistency or availability.",
            points: [
                "CP: better to refuse than to answer wrong. Money, stock, locks",
                "AP: always answers, the data agree later. A feed, a cart, counters",
                "Breaks are inevitable, so the choice is only between C and A",
                "Without a break the choice is another one: latency or consistency (PACELC)"
            ],
            example: "Example: etcd is CP, Cassandra with its usual settings is AP.", source: "common knowledge"
        )),
        .twice: ("How not to charge money twice?", CardBody(
            lead: "Make the operation idempotent: the same request again returns the first result.",
            points: [
                "The client sends a key, one for each attempt to pay",
                "The key is kept under a unique index, in one transaction with the charge",
                "A repeat with the same key gets the answer that was kept",
                "Events go out through an outbox, the receiver drops repeats by number"
            ],
            example: "Say a word about reconciliation with the bank: it catches what has slipped by.", source: "common knowledge"
        )),
        .status: ("What is the status of the invoice export on the portal?", CardBody(
            lead: "In progress: the exchange with the accounting system is ready, we wait for the test access.",
            points: [
                "Done: the export of invoices and the check of required fields",
                "Left: sending again after an error, and a log for support",
                "In the way: no test access, asked for on December 24",
                "Next: a run on test data as soon as there is access"
            ],
            example: "The notes give no date.", source: "work-hub/TASKS.md, December 26"
        )),
        .who: ("And who is responsible for that?", CardBody(
            lead: "The integration team does the exchange, the administrator of the portal gives the access.",
            points: ["About the exchange write to the channel of the integration team", "The request for access was made on December 24"],
            source: "work-hub/PEOPLE.md, December 22"
        )),
        .deep: ("When did the check of partners go live?", CardBody(
            lead: "On December 18, for new suppliers only.",
            points: ["The others are planned for January", "One mistake was fixed after the release, on December 19", "The task is closed, the rest has a task of its own"],
            source: "work-hub/RELEASES.md, December 19"
        )),
        .nothing: ("How many suppliers do we connect in February?", CardBody(
            lead: Phrase.noAnswerFound(.en), points: ["The closest thing found: the plan for January, 40 suppliers"], source: Phrase.foldersChecked(.en)
        )),
        .limit: ("What are the dates of the second stage?", CardBody())
    ]

    private static let russianHints: [HintTopic: (String, CardBody)] = [
        .sql: ("Как выбрать: SQL или NoSQL?", CardBody(
            lead: "По умолчанию SQL. NoSQL беру, когда известна нагрузка или форма данных, с которой SQL не справляется.",
            points: [
                "SQL: связи между данными, транзакции, отчёты и запросы, которых заранее не знаешь",
                "NoSQL: доступ по ключу, гибкая схема, очень много записи, рост на много серверов",
                "Цена NoSQL: связи и согласованность ложатся на код приложения",
                "Часто вместе: Postgres как основа, Redis для кэша, Elastic для поиска"
            ],
            example: "Пример: заказы и оплаты в Postgres, корзина и сессии в Redis.", source: "общие знания"
        )),
        .cap: ("Что такое CAP-теорема?", CardBody(
            lead: "Когда сеть между узлами рвётся, система сохраняет либо согласованность, либо доступность.",
            points: [
                "CP: лучше отказать, чем ответить неверно. Деньги, остатки, блокировки",
                "AP: отвечаем всегда, данные сойдутся позже. Лента, корзина, счётчики",
                "Разрывы сети неизбежны, поэтому выбираем только между C и A",
                "Без разрыва выбор другой: задержка или согласованность (PACELC)"
            ],
            example: "Пример: etcd это CP, Cassandra при обычных настройках AP.", source: "общие знания"
        )),
        .twice: ("Как не списать деньги дважды?", CardBody(
            lead: "Сделать операцию идемпотентной: повтор того же запроса возвращает первый результат.",
            points: [
                "Клиент присылает ключ идемпотентности, один на попытку оплаты",
                "Ключ хранится под уникальным индексом в одной транзакции со списанием",
                "Повтор с тем же ключом отдаёт сохранённый ответ",
                "События наружу через outbox, получатель отсеивает повторы по номеру"
            ],
            example: "Отдельно сказать про сверку с банком: она ловит то, что прошло мимо.", source: "общие знания"
        )),
        .status: ("Какой статус по выгрузке накладных на портале?", CardBody(
            lead: "В работе: обмен с учётной системой готов, ждём тестовый доступ.",
            points: [
                "Сделано: выгрузка накладных и проверка обязательных полей",
                "Осталось: повторная отправка при ошибке и журнал для поддержки",
                "Мешает: нет тестового доступа, запрошен 24 декабря",
                "Следующий шаг: прогон на тестовых данных, как дадут доступ"
            ],
            example: "Срок в записях не указан.", source: "work-hub/TASKS.md, 26 декабря"
        )),
        .who: ("А кто за это отвечает?", CardBody(
            lead: "Обмен делает команда интеграций, доступ выдаёт администратор портала.",
            points: ["По обмену писать в канал интеграций", "Заявка на доступ уже создана 24 декабря"], source: "work-hub/PEOPLE.md, 22 декабря"
        )),
        .deep: ("Когда выкатили проверку контрагентов?", CardBody(
            lead: "18 декабря, пока только для новых поставщиков.",
            points: [
                "Для остальных включение запланировано на январь", "После выкладки исправили одну ошибку, 19 декабря",
                "Задача закрыта, продолжение вынесено в отдельную"
            ],
            source: "work-hub/RELEASES.md, 19 декабря"
        )),
        .nothing: ("Сколько поставщиков подключим в феврале?", CardBody(
            lead: Phrase.noAnswerFound(.ru), points: ["Ближайшее, что нашлось: план на январь, 40 поставщиков"], source: Phrase.foldersChecked(.ru)
        )),
        .limit: ("Какие сроки по второму этапу?", CardBody())
    ]
}
