import CoreText
import Foundation
import IthildinKit
import Testing
@testable import NotchCore

@Test func everyPhraseIsInBothLanguages() {
    for phrase in Phrase.allCases {
        let pair = Phrase.table[phrase.rawValue]
        #expect(pair?.en.isEmpty == false && pair?.ru.isEmpty == false, "\(phrase)")
        #expect(pair?.en.contains { ("а"..."я").contains($0) } == false, "\(phrase)")
    }
    #expect(Phrase.table.count == Phrase.allCases.count)
    #expect(Phrase.settings(.en) == "Settings" && Phrase.settings(.ru) == "Настройки")
}

@Test func timesReadWell() {
    let en = Formatters(.en), ru = Formatters(.ru)
    #expect([5, 60, 75, 120].map(en.duration) == ["5 min", "1 h", "1 h 15 min", "2 h"])
    #expect(ru.duration(75) == "1 ч 15 мин")
    #expect(en.starts(in: 12) == "in 12 min" && ru.startsTitle(in: 12) == "Через 12 мин")
    #expect(en.left(43) == "43 min left" && ru.left(43) == "ещё 43 мин")
    #expect(en.clock(738) == "12:18" && en.clock(5) == "00:05")
    #expect([60, 59, 7, -3].map(en.countdown) == ["0:59", "0:59", "0:07", "0:00"])
    #expect(en.nowNext(in: 12) == "now, next meeting in 12 min" && ru.nowNext(in: 12) == "сейчас, до встречи 12 мин")
}

@Test func countsReadWell() {
    let en = Formatters(.en), ru = Formatters(.ru)
    #expect([1, 2, 5, 11, 21, 112].map(ru.people) == [
        "1 участник", "2 участника", "5 участников", "11 участников", "21 участник", "112 участников"
    ])
    #expect(en.people(1) == "1 person" && en.people(6) == "6 people")
    #expect(en.step("app", 4, of: 7) == "app, step 4 of 7" && ru.finished("app", 7, of: 7) == "app, 7 шагов из 7")
    #expect(en.synced(added: 3, changed: 0, removed: 1) == "3 added, 1 removed" && ru.synced(added: 3, changed: 0, removed: 1) == "Добавлено 3, удалено 1")
    #expect(en.countryDetail(previous: "DE", address: "203.0.113.42") == "Was: Germany. Address 203.0.113.42")
    #expect(ru.country("NL") == "Нидерланды")
}

@Test func daysReadWell() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
    #expect(Formatters(.en).shortDay(day, calendar: calendar) == "Mon 28" && Formatters(.ru).shortDay(day, calendar: calendar) == "Пн 28")
    #expect(Formatters(.en).longDay(day, calendar: calendar) == "December 28" && Formatters(.ru).longDay(day, calendar: calendar) == "28 декабря")
}

@Test func goodNewsGoAway() {
    let start = Date(timeIntervalSince1970: 0)
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    var lives = Lifetimes()
    lives.update(active: [.done, .synced, .work], isOpen: false, now: start)
    #expect(lives.nextDeadline == at(4))
    #expect(lives.expired(now: at(4)) == [.synced] && lives.expired(now: at(30)) == [.done, .synced])
    // Seen in the panel: stays while it is open and goes with it.
    lives.update(active: [.done], isOpen: true, now: at(5))
    #expect(lives.nextDeadline == nil && lives.expired(now: at(99)).isEmpty)
    lives.update(active: [.done], isOpen: false, now: at(99))
    #expect(lives.expired(now: at(99)) == [.done])
    // The next time everything begins anew.
    lives.update(active: [.work], isOpen: false, now: at(99))
    lives.update(active: [.done], isOpen: false, now: at(100))
    #expect(lives.nextDeadline == at(130))

    var summary = Lifetimes()
    summary.update(active: [.ready], isOpen: true, now: start)
    summary.update(active: [.ready], isOpen: false, now: at(40))
    #expect(summary.nextDeadline == at(100))
}

@Test func wordsOfTheSettings() throws {
    let en = Formatters(.en), ru = Formatters(.ru)
    #expect([1, 7, 90].map(en.days) == ["1 day", "7 days", "90 days"])
    #expect([1, 2, 5, 11, 21].map(ru.days) == ["1 день", "2 дня", "5 дней", "11 дней", "21 день"])
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    func day(_ day: Int, _ hour: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }
    let now = try day(25, 13)
    #expect(try en.recorded(day(25, 10), minutes: 30, now: now, calendar: calendar) == "today 10:00, 30 min")
    #expect(try ru.recorded(day(24, 16), minutes: 42, now: now, calendar: calendar) == "вчера 16:00, 42 мин")
    #expect(try ru.recorded(day(23, 12), minutes: 8, now: now, calendar: calendar) == "23 декабря 12:00, 8 мин")
    #expect(try [25, 24, 23].map { try en.recordedAt(day($0, 10), now: now, calendar: calendar) } == ["Today, 10:00", "Yesterday, 10:00", "Dec 23, 10:00"])
    #expect(try [25, 24, 23].map { try ru.recordedAt(day($0, 10), now: now, calendar: calendar) } == ["Сегодня, 10:00", "Вчера, 10:00", "23 дек, 10:00"])
    let lastYear = now.addingTimeInterval(-367 * 86_400)
    #expect(en.recordedAt(lastYear, now: now, calendar: calendar) == "Dec 23, 2025, 13:00")
    #expect(ru.recordedAt(lastYear, now: now, calendar: calendar) == "23 дек 2025, 13:00")
    func worked(_ minutes: Double, _ texts: Formatters) -> String { texts.workedAt(now.addingTimeInterval(-60 * minutes), now: now, calendar: calendar) }
    #expect([-3, 0.9, 5, 59.9].map { worked($0, en) } == ["just now", "just now", "5 min ago", "59 min ago"])
    #expect(worked(5, ru) == "5 мин назад" && worked(60, ru).hasPrefix("сегодня, ") && worked(24 * 60, en).hasPrefix("yesterday, "))
    #expect(worked(3 * 24 * 60, en).hasPrefix("Dec 22, "))
}

@Test func aLargePassReadsWell() {
    let en = Formatters(.en), ru = Formatters(.ru)
    #expect(en.largePass(added: 30, changed: 1, removed: 2) == "The sync wants to add 30, change 1, remove 2")
    #expect(ru.largePass(added: 0, changed: 0, removed: 26) == "Синхронизация хочет удалить 26")
    #expect(ru.alsoShown(by: "FlagSentry").hasPrefix("FlagSentry"))
}

/// The letters stand on the screen in the order they are written in.
@Test(arguments: ["echo אבג; rm גדה 12", "ls ١ - ٢ + a", "אבג | דהו"])
func partsOfACommandStayInTheirOrder(text: String) {
    func isInOrder(_ text: String) -> Bool {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let indices = runs.flatMap { run in
            var indices = [CFIndex](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetStringIndices(run, CFRange(), &indices)
            return indices
        }
        return indices == indices.sorted()
    }
    #expect(!isInOrder(text) && isInOrder(Formatters.leftToRight(text)))
}

@Test func plainTextIsLeftAlone() {
    #expect(Formatters.leftToRight("ls -l\nrm") == "ls -l\nrm")
    #expect(Formatters.leftToRight("é\n\nb").split(separator: "\n", omittingEmptySubsequences: false).count == 3)
}
