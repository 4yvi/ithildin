import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import IthildinKit
import NotchCore
import SyncCore

/// Everything the panel shows, as plain values. Equal ones are not drawn again.
struct PanelState: Equatable {
    struct Item: Equatable, Identifiable {
        var id: StateID
        var content: StateContent
    }

    struct Tab: Equatable, Identifiable {
        /// Days from today.
        var id: Int
        var title: String
    }

    struct Session: Equatable, Identifiable {
        var id: String
        var name: String
        var state: StateID
        var progress: Double?
        var content: StateContent
    }

    struct Country: Equatable {
        /// Nil while it is not known.
        var code: String?
        var text: String
    }

    struct Sync: Equatable {
        var isRunning: Bool
        var text: String
    }

    struct Day: Equatable {
        var offset: Int
        /// "Today", or "December 28".
        var title: String
        var tabs: [Tab]
        var schedule: DaySchedule
        var selected: String?
        var style: CalendarStyle
        var access: AccessState
        /// Whether asking for the access leads anywhere.
        var canAsk: Bool
        /// Recordings with a summary, by event.
        var summaries: [String: String]
    }

    var mode = NotchMode.shut
    var lang = Lang.en
    /// The main one first.
    var items: [Item] = []
    var cardSecondsLeft = 0
    var day: Day?
    var sessions: [Session] = []
    var isClaudeConnected = true
    var hasClaude = true
    /// The bottom line. Nil for a part that is switched off.
    var country: Country?
    var sync: Sync?

    var texts: Formatters { Formatters(lang) }
}

extension ContentBuilder {
    static let sessionLimit = 4

    func panel(_ presentation: Presentation, visible: [StateID], dayOffset: Int, selected: String?) -> PanelState {
        var state = PanelState()
        state.mode = presentation.mode
        state.lang = settings.language
        if presentation.mode == .shut { return state }
        state.items = visible.map { PanelState.Item(id: $0, content: content(of: $0)) }
        if presentation.mode == .card {
            state.cardSecondsLeft = presentation.cardSecondsLeft
            return state
        }
        state.day = day(offset: dayOffset, selected: selected)
        state.hasClaude = settings.enabledParts.contains(.claude)
        // Hooks may also stand in the settings of a single project.
        state.isClaudeConnected = services.claude.hookStatus != .notInstalled || !services.claude.sessions.isEmpty
        state.sessions = sessions.map { session in
            let id = Self.state(of: session.status)
            return PanelState.Session(
                id: session.id, name: session.project, state: id,
                progress: id == .idle ? nil : session.steps.map { Double($0.done) / Double(max(1, $0.total)) }, content: content(of: id)
            )
        }
        state.country = settings.enabledParts.contains(.flag) && services.country.isReady ? country : nil
        state.sync = settings.enabledParts.contains(.mirror) && services.sync.isReady ? sync : nil
        return state
    }

    private func day(offset: Int, selected: String?) -> PanelState.Day {
        let calendar = services.states.calendar, today = services.states.now, lang = settings.language
        func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        let tabs = DayTabs.offsets(today: today, calendar: calendar).map { offset -> PanelState.Tab in
            let title = switch offset {
            case 0: Phrase.today(lang)
            case 1: Phrase.tomorrow(lang)
            default: texts.shortDay(date(offset), calendar: calendar)
            }
            return PanelState.Tab(id: offset, title: title)
        }
        let shown = tabs.first { $0.id == offset } ?? tabs[0]
        let ready = services.recorder.recent.filter { $0.stage == .ready }
        return PanelState.Day(
            offset: shown.id, title: shown.id > 1 ? texts.longDay(date(shown.id), calendar: calendar) : shown.title, tabs: tabs,
            schedule: schedule(dayOffset: shown.id), selected: selected, style: settings.calendarStyle, access: services.calendar.access,
            canAsk: services.calendar.isReady,
            summaries: Dictionary(ready.compactMap { row in row.eventID.map { ($0, row.id) } }, uniquingKeysWith: { first, _ in first })
        )
    }

    private var country: PanelState.Country {
        switch services.country.state {
        case .known(let code, _, _, _): PanelState.Country(code: code, text: texts.country(code))
        case .offline: PanelState.Country(text: Phrase.noConnection(settings.language))
        case .unknown: PanelState.Country(text: Phrase.checkingCountry(settings.language))
        }
    }

    private var sync: PanelState.Sync {
        let phrase: Phrase = switch services.sync.state {
        case _ where settings.isSyncPaused: .syncPaused
        case .paused: .syncPaused
        case .running: .syncRunning
        case .idle: .syncDone
        case .notConfigured: .chooseCalendars
        case .noAccess: .syncNoAccess
        case .standby: .syncStandby
        case .blocked: .syncBlocked
        case .failed: .syncFailed
        }
        return PanelState.Sync(isRunning: phrase == .syncRunning, text: phrase(settings.language))
    }
}
