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

    /// "0:24", then "2:05": since the beginning of a meeting.
    public func elapsed(_ seconds: Int) -> String { String(format: "%d:%02d", max(0, seconds) / 60, max(0, seconds) % 60) }

    /// "30 s", from a minute on "2 min"
    public func life(_ seconds: Int) -> String { seconds < 60 ? "\(seconds) " + pick("s", "с") : minutes(seconds / 60) }
    public func minutes(_ minutes: Int) -> String { "\(minutes) " + pick("min", "мин") }

    /// "1 h 15 min"
    public func duration(_ total: Int) -> String {
        if total < 60 { return minutes(total) }
        let hours = "\(total / 60) " + pick("h", "ч")
        return total % 60 == 0 ? hours : hours + " " + minutes(total % 60)
    }

    /// "30 days"
    public func days(_ count: Int) -> String {
        "\(count) " + pick(count == 1 ? "day" : "days", Self.plural(count, "день", "дня", "дней"))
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

    /// "40 s", "2 min 15 s"
    public func seconds(_ count: Int) -> String {
        let rest = "\(count % 60) " + pick("s", "с")
        return count < 60 ? rest : minutes(count / 60) + " " + rest
    }

    // MARK: - Speech models

    /// "6.1%"
    public func percent(_ value: Double) -> String { String(format: "%.1f%%", locale: locale, value) }

    public func megabytes(_ count: Int) -> String { "\(count) " + pick("MB", "МБ") }

    /// "Russian (Russia)" for "ru_RU".
    public func language(_ id: String) -> String {
        let name = locale.localizedString(forIdentifier: id) ?? id
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    public func appleDoesNotKnow(_ language: String) -> String {
        let name = self.language(language)
        return pick(
            "Apple does not know this language: \(name). Choose another language or model in Settings.",
            "Apple не знает этот язык: \(name). Выбери в настройках другой язык или другую модель."
        )
    }

    /// How far another transcript is.
    public func transcribing(_ model: String, _ percent: Int) -> String { pick("\(model): transcribing \(percent)%", "\(model): расшифровываю, \(percent)%") }
    public func downloading(_ model: String, _ percent: Int) -> String {
        pick("\(model): downloading what it needs, \(percent)%", "\(model): скачиваю нужное, \(percent)%")
    }
    public func downloading(_ percent: Int) -> String { pick("downloading, \(percent)%", "скачиваю, \(percent)%") }
    public func notDownloaded(_ why: String) -> String { pick("The model has not been downloaded. \(why)", "Модель не скачана. \(why)") }
    public func notFinished(_ model: String) -> String {
        pick("The transcript by \(model) was not finished.", "Расшифровка \(model) не доделана.")
    }

    public func languageIsMissing(_ language: String) -> String {
        let name = self.language(language)
        return pick("The language is not on this Mac: \(name)", "Этого языка нет на этом Mac: \(name)")
    }

    // MARK: - Things

    /// A warning: the owner must not decide upon what is not seen.
    public func notShown(_ count: Int) -> String {
        pick(
            "Not all of it is here: \(count) more character\(count == 1 ? "" : "s"). See the rest in the terminal.",
            "Здесь не всё: ещё \(count) \(Self.plural(count, "символ", "символа", "символов")). Остальное смотри в терминале."
        )
    }

    /// Somebody else's words from left to right, whatever letters are in them. Otherwise a few Hebrew letters would show the
    /// parts of a command in another order than they run in. Only for the screen.
    public static func leftToRight(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "\u{2066}\u{202D}\($0)\u{202C}\u{2069}" }.joined(separator: "\n")
    }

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

    /// "Dry run: 3 to add, 1 to remove. Nothing was changed."
    public func dryRun(added: Int, changed: Int, removed: Int) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(pick("\(added) to add", "добавить \(added)")) }
        if changed > 0 { parts.append(pick("\(changed) to change", "изменить \(changed)")) }
        if removed > 0 { parts.append(pick("\(removed) to remove", "удалить \(removed)")) }
        if parts.isEmpty { return pick("Dry run: the calendars agree already.", "Пробный прогон: календари уже совпадают.") }
        return pick("Dry run: ", "Пробный прогон: ") + parts.joined(separator: ", ") + pick(". Nothing was changed.", ". Ничего не изменено.")
    }

    /// A pass that is larger than usual waits for an answer.
    public func largePass(added: Int, changed: Int, removed: Int) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(pick("add \(added)", "добавить \(added)")) }
        if changed > 0 { parts.append(pick("change \(changed)", "изменить \(changed)")) }
        if removed > 0 { parts.append(pick("remove \(removed)", "удалить \(removed)")) }
        return pick("The sync wants to ", "Синхронизация хочет ") + parts.joined(separator: ", ")
    }

    public func marksLost(_ count: Int) -> String {
        pick(
            "\(count) cop\(count == 1 ? "y has" : "ies have") lost the mark of the sync",
            "Копий без метки синхронизации: \(count)"
        )
    }

    /// Copies changed by the owner, or of unknown origin.
    public func leftAlone(_ count: Int) -> String {
        pick("\(count) cop\(count == 1 ? "y" : "ies") the sync does not touch", "Копий, которые синхронизация не трогает: \(count)")
    }

    /// "January 28, 14:00"
    public func moment(_ date: Date, isAllDay: Bool, calendar: Calendar) -> String {
        longDay(date, calendar: calendar) + (isAllDay ? "" : ", " + clock(DayMinute.of(date, calendar: calendar)))
    }

    /// The end of a removal.
    public func removed(_ count: Int, refused: Int) -> String {
        if count == 0 { return Phrase.nothingRemoved(lang) }
        if refused == 0 { return Phrase.mirroredEventsRemoved(lang) }
        return pick("\(count) removed, \(refused) changed meanwhile and left alone.", "Удалено: \(count). Изменились и остались: \(refused).")
    }

    public func alsoShown(by app: String) -> String {
        pick("\(app) is running and shows the country too. It does no harm, you can quit it.", "\(app) запущен и тоже показывает страну. Это не мешает, его можно закрыть.")
    }

    /// - Parameter others: marked events that stay.
    public func removal(of count: Int, others: Int = 0) -> String {
        let rest = others == 0 ? "" : pick(
            " \(others) more stay\(others == 1 ? "s" : ""): changed by you or of unknown origin.", " Останутся \(others): изменены тобой или неизвестно чьи."
        )
        if count == 0 { return Phrase.nothingToRemove(lang) + rest }
        let events = Self.plural(count, "перенесённое событие", "перенесённых события", "перенесённых событий")
        let verb = Self.plural(count, "Удалится", "Удалятся", "Удалятся")
        return pick(
            "This removes \(count) mirrored event\(count == 1 ? "" : "s"). Your own events stay.",
            "\(verb) \(count) \(events). Свои события останутся."
        ) + rest
    }

    /// Which program still does the work of a part.
    public func stillDoneBy(_ app: String) -> String { pick("\(app) still does this", "Этим ещё занимается \(app)") }

    public func quitFirst(_ app: String) -> String { pick("Quit \(app) first, then take over", "Сначала заверши \(app), потом можно перенять") }

    /// What taking over the recordings means. `losing`: how many of them are older already.
    public func takeover(keepAudioDays days: Int, losing count: Int) -> String {
        if days <= 0 { return pick("Sound is kept for ever, nothing is deleted.", "Звук хранится всегда, ничего не удаляется.") }
        let kept = pick("Sound is kept for \(self.days(days)). ", "Звук хранится \(self.days(days)). ")
        if count == 0 { return kept + pick("No recording is older yet.", "Записей старше пока нет.") }
        let recordings = Self.plural(count, "записи", "записей", "записей")
        return kept + pick(
            "\(count) older recording\(count == 1 ? "" : "s") will lose the sound in a day, the texts stay.",
            "Через день звук удалится у \(count) \(recordings) старше этого срока, тексты останутся."
        )
    }

    /// "today 10:00, 30 min", "December 23 12:10, 8 min"
    public func recorded(_ start: Date, minutes: Int, now: Date, calendar: Calendar) -> String {
        let days = Self.days(from: start, to: now, calendar)
        let day = days == 0 ? Phrase.todaySmall(lang) : days == 1 ? Phrase.yesterday(lang) : longDay(start, calendar: calendar)
        return "\(day) \(clock(DayMinute.of(start, calendar: calendar))), \(duration(minutes))"
    }

    /// "Today, 10:00", "Dec 23, 12:10", "Dec 23, 2025, 12:10"
    public func recordedAt(_ start: Date, now: Date, calendar: Calendar) -> String {
        let days = Self.days(from: start, to: now, calendar)
        let day = days == 0 ? Phrase.today(lang) : days == 1 ? pick("Yesterday", "Вчера") : shortDate(start, now: now, calendar: calendar)
        return "\(day), \(clock(DayMinute.of(start, calendar: calendar)))"
    }

    /// When a session was last at work: "just now", "5 min ago", and from an hour on "today, 10:00" or "Dec 23, 12:10".
    public func workedAt(_ moment: Date, now: Date, calendar: Calendar) -> String {
        let minutes = Int(now.timeIntervalSince(moment) / 60)
        if minutes < 1 { return pick("just now", "только что") }
        if minutes < 60 { return self.minutes(minutes) + pick(" ago", " назад") }
        let text = recordedAt(moment, now: now, calendar: calendar)
        // A month keeps its capital.
        return Self.days(from: moment, to: now, calendar) < 2 ? text.lowercased() : text
    }

    private static func days(from start: Date, to now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0
    }

    public func more(_ count: Int) -> String { pick("\(count) more", "ещё \(count)") }
    public func showMore(_ count: Int) -> String { pick("Show \(count) more", "Показать ещё \(count)") }

    // MARK: - Hints

    /// Empty: in all the projects.
    public func searching(_ folder: String) -> String {
        pick("looking in ", "ищу: ") + (folder.isEmpty ? pick("the projects", "проекты") : folder) + "…"
    }

    /// "the limit is renewed at 14:00"
    public func limitEnds(_ date: Date, calendar: Calendar) -> String {
        pick("the limit is renewed at ", "лимит обновится в ") + clock(DayMinute.of(date, calendar: calendar))
    }

    public func bringingSpeechModel(_ percent: Int) -> String { pick("Downloading the speech model, ", "Скачиваю модель речи, ") + "\(percent)%" }

    public func indexed(_ count: Int) -> String {
        pick("\(count) file\(count == 1 ? "" : "s") indexed", "\(Self.plural(count, "Проиндексирован", "Проиндексировано", "Проиндексировано")) \(count) \(Self.plural(count, "файл", "файла", "файлов"))")
    }

    // MARK: - Days

    /// "Mon 28"
    public func shortDay(_ date: Date, calendar: Calendar) -> String {
        var calendar = calendar
        calendar.locale = locale
        let name = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        return "\(name.prefix(1).uppercased())\(name.dropFirst()) \(calendar.component(.day, from: date))"
    }

    /// "Dec 28", in another year "Dec 28, 2025"
    private func shortDate(_ date: Date, now: Date, calendar: Calendar) -> String {
        var calendar = calendar
        calendar.locale = locale
        let day = calendar.component(.day, from: date)
        // Russian ones end with a full stop.
        let month = calendar.shortMonthSymbols[calendar.component(.month, from: date) - 1].replacing(".", with: "")
        let text = pick("\(month) \(day)", "\(day) \(month)"), year = calendar.component(.year, from: date)
        return year == calendar.component(.year, from: now) ? text : text + pick(", ", " ") + "\(year)"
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

private enum DayMinute {
    static func of(_ date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}
