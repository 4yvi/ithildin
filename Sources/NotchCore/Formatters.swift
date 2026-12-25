import Foundation
import IthildinKit

/// Texts with numbers, names and dates in them.
public struct Formatters: Equatable, Sendable {
    public var lang: Lang

    public init(_ lang: Lang) { self.lang = lang }

    private func pick(_ en: String, _ ru: String) -> String { lang == .en ? en : ru }

    private var locale: Locale { Locale(identifier: pick("en_US", "ru_RU")) }

    // MARK: - Time

    /// "12:34" out of minutes of a day, or of seconds of a recording.
    public func clock(_ value: Int) -> String { String(format: "%02d:%02d", value / 60, value % 60) }

    /// "0:59", for the last minute.
    public func countdown(_ seconds: Int) -> String { String(format: "0:%02d", max(0, min(59, seconds))) }

    public func minutes(_ minutes: Int) -> String { "\(minutes) " + pick("min", "мин") }

    /// "1 h 15 min"
    public func duration(_ total: Int) -> String {
        if total < 60 { return minutes(total) }
        let hours = "\(total / 60) " + pick("h", "ч")
        return total % 60 == 0 ? hours : hours + " " + minutes(total % 60)
    }

    public func starts(in minutes: Int) -> String { pick("in ", "через ") + duration(minutes) }

    /// The same at the beginning of a line.
    public func startsTitle(in minutes: Int) -> String { pick("In ", "Через ") + duration(minutes) }

    public func left(_ minutes: Int) -> String { pick(duration(minutes) + " left", "ещё " + duration(minutes)) }

    public func free(for minutes: Int) -> String { pick("free for ", "свободно ") + duration(minutes) }

    public func free(until minute: Int) -> String { pick("free until ", "свободно до ") + clock(minute) }

    public func nowNext(in minutes: Int) -> String {
        Phrase.now(lang) + pick(", next meeting in ", ", до встречи ") + duration(minutes)
    }

    public func meeting(in seconds: Int) -> String { pick("Meeting in ", "Встреча через ") + countdown(seconds) }

    // MARK: - Things

    public func recording(_ seconds: Int) -> String { pick("Recording ", "Идёт запись ") + clock(seconds) }

    public func recorded(_ seconds: Int) -> String { pick("Recorded ", "Записано ") + clock(seconds) }

    public func started(_ title: String) -> String { pick("Started: ", "Началась ") + title }

    /// "moon-base, step 4 of 7"
    public func step(_ project: String, _ done: Int, of total: Int) -> String {
        project + pick(", step \(done) of \(total)", ", шаг \(done) из \(total)")
    }

    public func finished(_ project: String, _ done: Int, of total: Int) -> String {
        let steps = Self.plural(done, "шаг", "шага", "шагов")
        return project + pick(", \(done) of \(total) steps", ", \(done) \(steps) из \(total)")
    }

    public func syncing(_ first: String, _ second: String, done: Int, of total: Int) -> String {
        "\(first) " + pick("and", "и") + " \(second), " + pick(
            "\(done) of \(total) events", "\(done) \(Self.plural(done, "событие", "события", "событий")) из \(total)"
        )
    }

    public func synced(added: Int, changed: Int, removed: Int) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(pick("\(added) added", "добавлено \(added)")) }
        if changed > 0 { parts.append(pick("\(changed) changed", "изменено \(changed)")) }
        if removed > 0 { parts.append(pick("\(removed) removed", "удалено \(removed)")) }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    public func people(_ count: Int) -> String {
        pick(count == 1 ? "1 person" : "\(count) people", "\(count) \(Self.plural(count, "участник", "участника", "участников"))")
    }

    public func country(_ code: String) -> String { locale.localizedString(forRegionCode: code) ?? code }

    public func countryDetail(previous: String?, address: String) -> String {
        (previous.map { pick("Was: ", "Было: ") + country($0) + ". " } ?? "") + pick("Address ", "Адрес ") + address
    }

    public func more(_ count: Int) -> String { pick("\(count) more", "ещё \(count)") }

    // MARK: - Days

    /// "Mon 28"
    public func shortDay(_ date: Date, calendar: Calendar) -> String {
        var calendar = calendar
        calendar.locale = locale
        let name = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        return "\(name.prefix(1).uppercased())\(name.dropFirst()) \(calendar.component(.day, from: date))"
    }

    /// "December 28"
    public func longDay(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateFormat = pick("MMMM d", "d MMMM")
        return formatter.string(from: date)
    }

    static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = count % 100, units = count % 10
        if (11...14).contains(tens) { return many }
        return units == 1 ? one : (2...4).contains(units) ? few : many
    }
}
