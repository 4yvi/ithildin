import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore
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
        /// "working", or when it was last at work.
        var detail: String
        var progress: Double?
        var mark: Mark?
        /// Nil when nobody knows where it runs.
        var button: StateButton?
    }

    struct Recording: Equatable, Identifiable {
        var id: String
        var when: String
        var title: String
        /// How far it is while there is something to wait for.
        var note: String?
        var hasFailed = false
        var buttons: [StateButton]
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
    var shortcuts = ShortcutTips()
    var lang = Lang.en
    /// The main one first.
    var items: [Item] = []
    var cardSecondsLeft = 0
    var day: Day?
    /// Those that work, wait or have done something, the most urgent ones first.
    var sessions: [Session] = []
    var isClaudeConnected = true
    var hasClaude = true
    /// Whether anything about Claude Code stands under the day.
    var hasSessions: Bool { hasClaude && (!isClaudeConnected || !sessions.isEmpty) }
    /// The way to record something that has not been noticed as a call. Nil during a call and a recording: they have their own.
    struct Recorder: Equatable {
        var title: String
        /// Why nothing has come of it.
        var problem: String?
        var button: StateButton
    }

    struct Hints: Equatable {
        var isOn = false
        var status = ""
        var mode = HintMode.work
        /// The owner asks a question by voice.
        var isHearing = false
        /// The microphone is open, for that or outside a meeting.
        var isListening = false
        /// What its button does now.
        var microphone = ""
        /// What has been understood of the question so far.
        var heard = ""
        /// Instead of the status, with the title of the button that may help.
        var problem, remedy: String?
        /// The button opens the settings. Otherwise it asks the system for the sound.
        var leadsToSettings = false
        /// Of the button that keeps his own voice out of the hints for this call, or lets it in again.
        var ownerTitle: String?
        var isOwnerMuted = false
        var color = Palette.hint
    }

    /// Nil when the part is switched off.
    var hints: Hints?
    var recorder: Recorder?
    /// The latest ones, the newest first.
    var recordings: [Recording] = []
    /// How many older ones there are.
    var hiddenRecordings = 0
    /// The bottom line. Nil for a part that is switched off.
    var country: Country?
    var sync: Sync?

    var texts: Formatters { Formatters(lang) }
}

extension ContentBuilder {
    static let sessionLimit = 4
    /// The recordings in the panel when it opens, and how many come with a click.
    nonisolated static let recordingLimit = 3, recordingStep = 5

    func panel(_ presentation: Presentation, visible: [StateID], dayOffset: Int, selected: String?, recordings: Int = recordingLimit) -> PanelState {
        var state = PanelState()
        state.mode = presentation.mode
        state.lang = settings.language
        if presentation.mode == .shut { return state }
        state.shortcuts = shortcutTips
        state.items = visible.filter { $0.spec.part != .hint }.map { PanelState.Item(id: $0, content: content(of: $0)) }
        if presentation.mode == .card {
            state.cardSecondsLeft = presentation.cardSecondsLeft
            return state
        }
        state.day = day(offset: dayOffset, selected: selected)
        state.hasClaude = settings.enabledParts.contains(.claude)
        // Hooks may also stand in the settings of a single project.
        state.isClaudeConnected = services.claude.hookStatus != .notInstalled || services.claude.sessions.contains { !$0.isSilent }
        state.sessions = state.isClaudeConnected ? listed.map(row) : []
        state.items.removeAll { isListed($0.id, main: visible.first, in: state.sessions) }
        state.hints = settings.enabledParts.contains(.hint) && services.hints.isReady ? hints : nil
        state.recorder = recorder
        (state.recordings, state.hiddenRecordings) = newest(recordings)
        state.country = settings.enabledParts.contains(.flag) && services.country.isReady ? country : nil
        state.sync = settings.enabledParts.contains(.mirror) && services.sync.isReady ? sync : nil
        return state
    }

    // MARK: - Hints

    private var hints: PanelState.Hints {
        let lang = settings.language, now = services.hints.hints
        let status: Phrase = switch now.phase {
        case .off: .hintsOff
        case .starting: .startingClaude
        case .ready: .hintsReady
        case .room: .hintsHearYou
        case .paused: .hintsPaused
        case .checking: .hintsChecking
        case .headphones: .hintsNeedHeadphones
        case .resting: .hintsResting
        case .meeting(let isRecorded): isRecorded ? .hintsHearOthers : now.owner == .heard ? .hintsHearBoth : .hintsHearCall
        case .hearing: .hintsHearYou
        }
        let button: Phrase = switch now.microphone {
        case .ask: .askByVoice
        case .finish: .finishQuestion
        case .listen: .listenToMe
        case .mute: .doNotListen
        }
        var hints = PanelState.Hints(
            isOn: now.isOn, status: status(lang), mode: settings.hints.mode, isHearing: now.phase == .hearing,
            isListening: now.phase == .hearing || now.hearsRoom, microphone: button(lang), heard: now.heard,
            problem: now.trouble?.text(lang), color: settings.hintColor
        )
        if now.owner != .apart { hints.ownerTitle = (now.owner == .muted ? Phrase.hearMe : .doNotHearMe)(lang) }
        hints.isOwnerMuted = now.owner == .muted
        switch now.trouble {
        case .needsMicrophone: hints.remedy = Phrase.allowMicrophone(lang)
        case .needsCallAudio: hints.remedy = Phrase.allowCallAudio(lang)
        case .noSpeechModel(nil): (hints.remedy, hints.leadsToSettings) = (Phrase.openSettings(lang), true)
        default: break
        }
        return hints
    }

    // MARK: - Sessions

    /// Asking, stopped, working, then those that have finished, the latest first. Not those still waiting for a first task.
    private var listed: [ClaudeSession] {
        let order: [StateID: Int] = [.ask: 0, .err: 1, .work: 2]
        func place(_ session: ClaudeSession) -> Int { order[Self.state(of: session.status)] ?? 3 }
        return sessions.filter { !$0.isBackground && ($0.status != .idle || $0.workedAt != nil) }.enumerated().sorted { a, b in
            let first = place(a.element), second = place(b.element)
            if first != second { return first < second }
            let left = a.element.workedAt ?? .distantPast, right = b.element.workedAt ?? .distantPast
            // The others keep the order they have in the notch.
            return first == 3 && left != right ? left > right : a.offset < b.offset
        }.map(\.element)
    }

    private func row(_ session: ClaudeSession) -> PanelState.Session {
        let id = Self.state(of: session.status), isOver = id == .done || id == .idle, states = services.states
        return PanelState.Session(
            id: session.id, name: name(of: session), state: id,
            detail: isOver
                ? texts.workedAt(session.workedAt ?? session.updatedAt, now: states.now, calendar: states.calendar)
                : id.name(settings.language).lowercased(),
            progress: isOver ? nil : session.steps.map { Double($0.done) / Double(max(1, $0.total)) }, mark: isOver ? session.isUnseen ? .tick : nil : Self.marks[id],
            button: open(session)
        )
    }

    /// Whether the list below says it already. An error stays above too: only there is its reason.
    private func isListed(_ id: StateID, main: StateID?, in rows: [PanelState.Session]) -> Bool {
        guard id == .done || id == .work && main != .work else { return false }
        return settings.enabledParts.contains(.claude) && rows.prefix(Self.sessionLimit).contains { $0.state == id }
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

    /// Neither a call nor a recording is on.
    private var isRecorderFree: Bool {
        let recorder = services.recorder
        guard settings.enabledParts.contains(.meet), recorder.isReady, recorder.recorderTakeover == nil, recorder.callName == nil else { return false }
        return switch recorder.phase {
        case .idle, .noPermission: true
        case .standby, .inCall, .offering, .recording, .askingStop: false
        }
    }

    var recorder: PanelState.Recorder? {
        if !isRecorderFree { return nil }
        let lang = settings.language
        return PanelState.Recorder(
            title: (services.recorder.recent.isEmpty ? Phrase.meetingRecorder : .recentMeetings)(lang), problem: services.recorder.recorderNote?(lang),
            button: StateButton(Phrase.startRecording(lang), .record)
        )
    }

    /// Not during a call: whoever sees the screen then need not know what the others were about.
    func newest(_ count: Int) -> (shown: [PanelState.Recording], hidden: Int) {
        if !isRecorderFree { return ([], 0) }
        let all = services.recorder.recent.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
        return (all.prefix(count).map(recording), max(0, all.count - count))
    }

    var latest: [PanelState.Recording] { newest(Self.recordingLimit).shown }

    private func recording(_ row: RecordingRow) -> PanelState.Recording {
        let lang = settings.language, states = services.states
        let transcript = StateButton(Phrase.transcript(lang), .openTranscript(row.id))
        var shown = PanelState.Recording(
            id: row.id, when: texts.recordedAt(row.startedAt, now: states.now, calendar: states.calendar),
            title: row.title ?? Phrase.callWithoutAnEvent(lang), buttons: row.hasTranscript ? [transcript] : []
        )
        switch row.stage {
        case .ready:
            // Without any file the window says so and leads to the folder.
            shown.buttons = (row.hasSummary ? [StateButton(Phrase.summary(lang), .openSummary(row.id))] : []) + [transcript]
            // The recording is as good as before. The window with the transcripts says why.
            if let other = services.recorder.another(of: row.id), !other.isActive {
                (shown.note, shown.hasFailed) = (other.model.title + ": " + Phrase.newTranscriptFailed(lang), true)
            }
        case .transcribing(let progress):
            shown.note = row.hasTranscript ? Phrase.summarizingNow(lang) : Phrase.transcribingNow(lang) + " \(Int((progress * 100).rounded()))%"
        case .waiting:
            shown.note = Phrase.waitsForItsTurn(lang)
        case .failed:
            (shown.note, shown.hasFailed) = (Phrase.failedSmall(lang), true)
            shown.buttons.append(StateButton(Phrase.transcribe(lang), .transcribe(row.id)))
        }
        return shown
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
