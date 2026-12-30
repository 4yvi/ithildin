import CalendarCore
import IthildinKit
import NotchCore
import SwiftUI

extension DayEvent.Source {
    var rgba: RGBA { self == .work ? Palette.blue : Palette.teal }
}

/// Words about a meeting at this moment.
struct EventText {
    var schedule: DaySchedule
    var lang: Lang
    private var texts: Formatters { Formatters(lang) }

    init(_ schedule: DaySchedule, _ lang: Lang) {
        self.schedule = schedule
        self.lang = lang
    }

    private var now: Int { schedule.now ?? 0 }

    /// Under a title: "10:00, ended", "43 min left", "in 28 min".
    func when(_ event: DayEvent) -> String {
        if schedule.now == nil { return texts.clock(event.start) }
        return switch schedule.phase(of: event) {
        case .past: texts.clock(event.start) + ", " + Phrase.ended(lang)
        case .now: texts.left(event.end - now)
        case .ahead: texts.starts(in: event.start - now)
        }
    }

    /// On the board.
    func status(_ event: DayEvent) -> String {
        if schedule.now == nil { return Phrase.planned(lang) }
        return switch schedule.phase(of: event) {
        case .past: Phrase.endedShort(lang)
        case .now: Phrase.inProgress(lang)
        case .ahead: texts.starts(in: event.start - now)
        }
    }

    func range(_ event: DayEvent) -> String { texts.clock(event.start) + "–" + texts.clock(event.end) }

    /// On a block of the tape, where a short one has no room for both ends.
    func block(_ event: DayEvent) -> String {
        if schedule.isNow(event) { return Phrase.inProgress(lang) + ", " + texts.left(event.end - now) }
        return event.end - event.start < 45 ? texts.clock(event.start) : range(event)
    }
}

/// What a view of the day needs to know.
struct DayContext {
    var day: PanelState.Day
    var lang: Lang

    var schedule: DaySchedule { day.schedule }
    var text: EventText { EventText(day.schedule, lang) }
    var texts: Formatters { Formatters(lang) }
    var selected: DayEvent? { schedule.event(day.selected) }

    func isSelected(_ event: DayEvent) -> Bool { event.id == day.selected }
    /// The others step back while one is chosen.
    func opacity(_ event: DayEvent) -> Double { selected == nil || isSelected(event) ? 1 : 0.42 }
    func color(_ event: DayEvent) -> Color { Color(event.source.rgba) }
}

/// A day in the way the owner has chosen.
struct DayView: View {
    var day: PanelState.Day
    var lang: Lang
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let context = DayContext(day: day, lang: lang)
        if day.access != .granted {
            HStack(spacing: 11) {
                Line(Phrase.noCalendarAccess(lang), limit: 2).foregroundStyle(Ink.dim)
                Spacer(minLength: 0)
                if day.canAsk {
                    Button(Phrase.allowAccess(lang)) { actions.perform(.askForCalendarAccess) }
                        .buttonStyle(PanelButtonStyle(fill: Color(Palette.blue), isSmall: true))
                } else {
                    Line(Phrase.notYet(lang)).foregroundStyle(Ink.faint).fixedSize()
                }
            }
            .padding(.vertical, 6)
        } else if day.schedule.events.isEmpty {
            Line(Phrase.nothingPlanned(lang)).foregroundStyle(Ink.dim).padding(.vertical, 10)
        } else {
            switch day.style {
            case .list: AgendaView(context: context)
            case .board: BoardView(context: context)
            case .road: withDetail(context) { RoadView(context: context) }
            case .tape: TapeView(context: context)
            case .radio: withDetail(context) { RadioView(context: context) }
            case .sound: withDetail(context) { SoundView(context: context) }
            case .city: withDetail(context) { CityView(context: context) }
            case .space: withDetail(context) { SpaceView(context: context) }
            }
        }
    }

    @ViewBuilder private func withDetail(_ context: DayContext, @ViewBuilder _ view: () -> some View) -> some View {
        view()
        if let event = context.selected { EventDetail(event: event, context: context).padding(.top, 8) }
    }
}

/// Time, link, people and overlaps of the chosen meeting.
struct EventDetail: View {
    var event: DayEvent
    var context: DayContext
    var insets = EdgeInsets(top: 10, leading: 13, bottom: 10, trailing: 13)
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let schedule = context.schedule, lang = context.lang, texts = context.texts, isPast = schedule.isPast(event)
        VStack(alignment: .leading, spacing: 0) {
            // 20.25 for the letters, and a little more: in the mock-up they share the line with smaller ones.
            Line(event.title, size: 13.5, weight: .semibold, lineHeight: 20.5, limit: 2)
            Line(context.text.range(event) + ", " + moment, lineHeight: 19.5).foregroundStyle(Ink.dim)
            if let link = event.link { LinkLine(link: link.url.absoluteString, lineHeight: 19.5) }
            Line(origin, lineHeight: 19.5, limit: 2).foregroundStyle(Ink.dim)
            if let overlap = schedule.overlap(of: event) {
                Line("\(Phrase.overlaps(lang)) \(overlap.event.title), \(texts.duration(overlap.minutes))", lineHeight: 19.5, limit: 2)
                    .foregroundStyle(Color(Palette.yellow))
            }
            if isPast, let summary = context.day.summaries[event.id] {
                Button { actions.perform(.openSummary(summary)) } label: {
                    Line(Phrase.openSummary(lang), lineHeight: 19.5)
                }
                .buttonStyle(LinkButtonStyle())
                .tip(button: .openSummary(summary), Phrase.openSummary(lang))
            }
        }
        .padding(insets)
        .padding(.leading, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0x141418))
        .overlay(alignment: .leading) { (isPast ? Color(hex: 0x5b5b66) : context.color(event)).frame(width: 3) }
        .clipShape(.rect(bottomTrailingRadius: 8, topTrailingRadius: 8))
    }

    private var moment: String {
        let lang = context.lang, texts = context.texts
        guard let now = context.schedule.now else { return context.day.tabs.first { $0.id == context.day.offset }?.title ?? "" }
        return switch context.schedule.phase(of: event) {
        case .past: Phrase.ended(lang)
        case .now: Phrase.inProgress(lang) + ", " + texts.left(event.end - now)
        case .ahead: texts.starts(in: event.start - now)
        }
    }

    private var origin: String {
        let calendar: Phrase = event.source == .work ? .workCalendar : .personalCalendar
        return ([calendar(context.lang)] + [event.attendees.map(context.texts.people), event.place].compactMap { $0 }).joined(separator: ", ")
    }
}
