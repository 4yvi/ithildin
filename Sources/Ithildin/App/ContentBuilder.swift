import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore
import SyncCore

/// Turns the answers of the services into words, numbers and buttons.
@MainActor
struct ContentBuilder {
    let services: Services
    let settings: Settings

    private var lang: Lang { settings.language }
    var texts: Formatters { Formatters(lang) }
    var time: DayTime { DayTime(services.states.now, calendar: services.states.calendar) }

    func schedule(dayOffset: Int) -> DaySchedule {
        let events = services.calendar.events(dayOffset: dayOffset)
            .filter { $0.source == .work ? settings.showsWork : settings.showsPersonal }
            .map(named)
        return DaySchedule(events: events, now: dayOffset == 0 ? time.minute : nil, preferred: services.recorder.eventID)
    }

    private func named(_ event: DayEvent) -> DayEvent {
        var event = event
        if event.title.allSatisfy(\.isWhitespace) { event.title = Phrase.untitled(lang) }
        return event
    }

    /// The next meeting. In the last hour of the day it may be one of tomorrow, then it begins after minute 1440.
    private func next(after day: DaySchedule) -> DayEvent? {
        // The real moments first: on the night the clocks change the minutes of the day do not tell what comes next.
        let now = services.states.now
        if let next = day.events.filter({ $0.begins.map { $0 > now } ?? false }).min(by: { ($0.begins ?? now) < ($1.begins ?? now) }) {
            return next
        }
        if let next = day.next { return next }
        guard time.minute >= 1380 else { return nil }
        // What runs over midnight is there tomorrow too, from its first minute.
        let running = Set(day.events.filter { $0.end == 1440 }.map(\.id))
        guard var event = schedule(dayOffset: 1).events.first(where: { $0.start > 0 || !running.contains($0.id) }), event.start < 60
        else { return nil }
        (event.start, event.end) = (event.start + 1440, event.end + 1440)
        return event
    }

    func content(of id: StateID) -> StateContent {
        switch id.spec.part {
        case .claude: claude(id)
        case .cal: calendar(id)
        case .meet: listening(meeting(id), id)
        case .mirror: sync(id)
        case .flag: country()
        case .hint: hint(id)
        case nil: StateContent()
        }
    }

    // MARK: - Claude

    static func state(of status: SessionStatus) -> StateID {
        switch status {
        case .idle: .idle
        case .working: .work
        case .waiting, .question: .ask
        case .done: .done
        case .failed: .err
        }
    }

    /// The most urgent ones first, then the latest. Requests keep their places while others come: a button must not get
    /// another meaning under the pointer.
    var sessions: [ClaudeSession] {
        services.claude.sessions.sorted {
            let a = Self.state(of: $0.status).spec.order, b = Self.state(of: $1.status).spec.order
            if a != b { return a > b }
            if ($0.request == nil) != ($1.request == nil) { return $0.request != nil }
            return $0.request == nil ? $0.updatedAt > $1.updatedAt : $0.updatedAt < $1.updatedAt
        }
    }

    /// A call or a recording is on: others may see the screen.
    var isOnCall: Bool {
        if services.recorder.callName != nil { return true }
        return switch services.recorder.phase {
        case .inCall, .offering, .recording, .askingStop: true
        case .idle, .noPermission, .standby: false
        }
    }

    /// The name of a session tells what it is about, that of the folder does not.
    func name(of session: ClaudeSession) -> String { isOnCall ? session.project : session.name ?? session.project }

    /// Without a program there is nothing to open.
    func open(_ session: ClaudeSession) -> StateButton? {
        session.host == nil ? nil : StateButton(Phrase.open(lang), .openHost(session.id))
    }

    static let marks: [StateID: Mark] = [.work: .spin, .ask: .ask, .done: .tick, .err: .bang]

    private func claude(_ id: StateID) -> StateContent {
        var content = StateContent(mark: Self.marks[id])
        guard let session = sessions.first(where: { Self.state(of: $0.status) == id && !$0.isSilent }) else { return content }
        let steps = session.steps, note = session.note.map { ": \($0)" } ?? "", name = name(of: session)
        let open = open(session).map { [$0] } ?? []
        switch id {
        case .work:
            content.title = Phrase.claudeIsWorking(lang)
            content.detail = steps.map { texts.step(name, $0.done, of: $0.total) } ?? name
            content.progress = steps.map { Double($0.done) / Double(max(1, $0.total)) }
        case .ask:
            guard let request = session.request else {
                content.title = Phrase.claudeHasQuestion(lang)
                content.detail = name + note
                content.buttons = open
                return content
            }
            let rules = request.rules.map { Self.always($0.place)(lang) + " " + $0.names }.joined(separator: "\n")
            content.title = Phrase.claudeNeedsPermission(lang)
            content.detail = name
            content.quote = Quote(request.question.text, hidden: request.question.hidden, rules: rules.isEmpty ? nil : rules)
            content.buttons = [StateButton(Phrase.allow(lang), .allow(request.id))]
                + (!rules.isEmpty ? [StateButton(Phrase.always(lang), .always(request.id))] : [])
                + [StateButton(Phrase.deny(lang), .deny(request.id))]
        case .done:
            content.title = Phrase.claudeIsDone(lang)
            content.detail = steps.map { texts.finished(name, $0.done, of: $0.total) } ?? name
            content.buttons = open
        default:
            content.title = Phrase.claudeStopped(lang)
            content.detail = name + note
            content.buttons = open
        }
        return content
    }

    private static func always(_ place: ClaudeSession.Rule.Place) -> Phrase {
        switch place {
        case .session: .alwaysInSession
        case .localSettings: .alwaysInProject
        case .projectSettings: .alwaysForProject
        case .userSettings: .alwaysEverywhere
        }
    }

    // MARK: - Calendar

    private func calendar(_ id: StateID) -> StateContent {
        let day = schedule(dayOffset: 0), time = time
        var content = StateContent()
        // The service knows which one it has meant.
        let news = services.calendar.news(of: id)
        let event = news.map { named($0.event) } ?? guess(id, day)
        switch id {
        case .soon:
            guard let event else {
                content.title = Phrase.noMoreMeetings(lang)
                return content
            }
            let left = event.begins.map { Int(($0.timeIntervalSince(services.states.now) / 60).rounded(.up)) } ?? event.start - time.minute
            content.text = left < 100 ? texts.minutes(left) : nil
            content.title = texts.startsTitle(in: left)
        case .last:
            let seconds = event.map(seconds) ?? 0
            content.text = texts.countdown(seconds)
            (content.isBold, content.repeatsEffect) = (true, true)
            content.title = texts.meeting(in: seconds)
        case .begun:
            content.text = event.map { texts.elapsed(-seconds(until: $0)) }
            (content.isBold, content.repeatsEffect) = (true, news?.isCalm == false)
            content.title = Phrase.meetingHasBegun(lang)
        default:
            content.text = Phrase.inProgress(lang)
            content.title = texts.started(event?.title ?? "")
            content.link = event?.link?.url.absoluteString
            content.buttons = join(event)
            return content
        }
        content.detail = event?.title ?? ""
        content.link = event?.link?.url.absoluteString
        content.buttons = join(event)
        if id == .begun, let event { content.buttons.append(StateButton(Phrase.alreadyHere(lang), .alreadyHere(event.id))) }
        return content
    }

    /// What the day alone tells. Not for a beginning: the owner would say that he is in another meeting.
    private func guess(_ id: StateID, _ day: DaySchedule) -> DayEvent? {
        switch id {
        case .begun: nil
        case .also: day.another ?? day.current ?? day.next
        default: next(after: day)
        }
    }

    /// Whole ones, by the real moment when it is known.
    private func seconds(until event: DayEvent) -> Int {
        event.begins.map { Int($0.timeIntervalSince(services.states.now).rounded(.up)) } ?? time.seconds(until: event.start)
    }

    /// A call may be joined with a button, besides its address.
    private func join(_ event: DayEvent?) -> [StateButton] {
        guard let event, let link = event.link, link.isCall else { return [] }
        let title = Phrase.joinMeeting(lang)
        return [StateButton(title, .openLink(link.url.absoluteString), label: title + ", " + event.title)]
    }

    // MARK: - Meetings

    /// How long the recording runs. Zero when it does not.
    private var recordedSeconds: Int {
        switch services.recorder.phase {
        case .recording(let since), .askingStop(let since): max(0, Int(services.states.now.timeIntervalSince(since)))
        default: 0
        }
    }

    private func meeting(_ id: StateID) -> StateContent {
        let day = schedule(dayOffset: 0)
        var event = day.event(services.recorder.eventID)
        // The offer is about the call that has just begun, the call without a recording is the one before it.
        if id == .call && services.states.active.contains(.offer) { event = day.events.first { day.isNow($0) && $0.id != event?.id } ?? event }
        let title = event?.title ?? services.recorder.callName ?? Phrase.callWithoutAnEvent(lang)
        let left = event.flatMap { day.isNow($0) ? ", " + texts.left($0.end - time.minute) : nil } ?? ""
        var content = StateContent()
        switch id {
        case .offer:
            content.mark = .ask
            content.title = Phrase.offerTitle(lang)
            content.detail = title
            content.link = event?.link?.url.absoluteString
            content.buttons = [StateButton(Phrase.record(lang), .record), StateButton(Phrase.notNow(lang), .notNow)]
        case .rec:
            content = StateContent(text: texts.clock(recordedSeconds), isBold: true, mark: .eq, markIsForMain: true)
            content.title = texts.recording(recordedSeconds)
            content.detail = title + left
            if let trouble = services.recorder.recordingTrouble {
                (content.mark, content.markIsForMain, content.detail) = (.bang, false, trouble(lang))
            }
            content.buttons = [StateButton(Phrase.stopRecording(lang), .stopRecording)]
        case .call:
            if let why = services.recorder.cutOffNote { return cutOff(why) }
            content.text = (event.flatMap { day.isNow($0) ? $0 : nil } ?? day.current).map { texts.minutes($0.end - time.minute) }
            content.title = Phrase.callTitle(lang)
            // Record has been pressed, and here is why nothing has come of it.
            content.detail = services.recorder.recorderNote?(lang) ?? title + left
            content.buttons = [StateButton(Phrase.record(lang), .record)]
        case .stop:
            if let why = services.recorder.cutOffNote { return cutOff(why) }
            let reason = services.recorder.stopReason
            content.mark = .ask
            content.title = [.callIsOver: Phrase.callIsOverTitle, .stillOn: .stillRecordingTitle][reason, default: .stopTitle](lang)
            content.detail = texts.recorded(recordedSeconds) + (reason == .silence ? "" : ". " + Phrase.stopsWithoutAnswer(lang))
            content.buttons = [
                StateButton(Phrase.stop(lang), .stopRecording), StateButton(Phrase.keepRecording(lang), .keepRecording)
            ]
        case .trans:
            if let id = services.recorder.transcribedAgain { return transcribingAgain(id) }
            let rows = services.recorder.recent
            // One that has just been handed over has no progress yet.
            let row = rows.first { if case .transcribing = $0.stage { true } else { false } } ?? rows.first { $0.stage == .waiting }
            if case .transcribing(let progress) = row?.stage {
                content.text = "\(Int((progress * 100).rounded()))%"
                content.progress = progress
            }
            content.title = Phrase.transcribing(lang)
            content.detail = row?.title ?? Phrase.callWithoutAnEvent(lang)
        default:
            if let new = services.recorder.newTranscript { return ready(new) }
            let row = services.recorder.recent.first { $0.stage == .ready }
            content.mark = .tick
            content.title = (row?.summaryProblem == nil ? Phrase.summaryReady : .transcriptReady)(lang)
            content.detail = row?.title ?? Phrase.callWithoutAnEvent(lang)
            let id = row?.id ?? "", hasOnlyTranscript = row.map { $0.hasTranscript && !$0.hasSummary } ?? false
            content.buttons = [
                StateButton(Phrase.open(lang), hasOnlyTranscript ? .openTranscript(id) : .openSummary(id)), StateButton(Phrase.later(lang), .later)
            ]
        }
        return content
    }

    private func title(ofRecording id: String) -> String {
        services.recorder.recent.first { $0.id == id }?.title ?? Phrase.callWithoutAnEvent(lang)
    }

    /// Another transcript is on its way. A download is told in words: the percentage beside the camera is that of the transcript.
    private func transcribingAgain(_ id: String) -> StateContent {
        let status = services.recorder.another(of: id)
        var content = StateContent(mark: .dots)
        content.title = [Phrase.transcribingAgain(lang), status?.model.title].compactMap(\.self).joined(separator: ": ")
        content.detail = title(ofRecording: id)
        switch status?.stage {
        case .transcribing(let percent):
            (content.text, content.mark, content.progress) = ("\(percent)%", nil, Double(percent) / 100)
        case .downloading(let percent): content.detail += ". " + Phrase.downloadingNeeded(lang) + ", \(percent)%"
        case .waiting, .stopped, nil: break
        }
        return content
    }

    private func ready(_ new: NewTranscript) -> StateContent {
        var content = StateContent(mark: .tick)
        content.title = Phrase.newTranscriptReady(lang) + ": " + new.model.title
        content.detail = title(ofRecording: new.id)
        content.buttons = [StateButton(Phrase.open(lang), .openVersion(new.id, new.model)), StateButton(Phrase.later(lang), .later)]
        return content
    }

    /// A recording has ended by itself.
    private func cutOff(_ why: Phrase) -> StateContent {
        var content = StateContent(mark: .bang)
        (content.title, content.detail) = (Phrase.recordingStopped(lang), why(lang))
        content.buttons = [StateButton(Phrase.recordAgain(lang), .record), StateButton(Phrase.dismiss(lang), .dismissCutOff)]
        return content
    }

    // MARK: - Hints

    /// While hints are on, the microphone of a meeting has their colour, and the notch their light.
    private func listening(_ content: StateContent, _ id: StateID) -> StateContent {
        guard id == .rec || id == .call, settings.enabledParts.contains(.hint), services.hints.hints.isOn else { return content }
        var content = content
        (content.iconColor, content.shinesAs) = (settings.hintColor, .hint)
        return content
    }

    private func hint(_ id: StateID) -> StateContent {
        let hints = services.hints.hints
        var content = StateContent(mark: id == .hear ? .eq : hints.isBusy ? .dots : nil)
        content.iconColor = settings.hintColor
        content.title = id == .hear ? Phrase.hearingYou(lang) : Phrase.hints(lang)
        content.detail = id == .hear ? hints.heard : ""
        return content
    }

    // MARK: - Sync and country

    private func sync(_ id: StateID) -> StateContent {
        var content = StateContent()
        if id == .sync {
            content.mark = .dots
            content.title = Phrase.syncingCalendars(lang)
            if case .running(let done, let total) = services.sync.state, total > 0 {
                content.progress = Double(done) / Double(total)
                content.detail = texts.syncing(services.sync.personalName, services.sync.workName, done: done, of: total)
            }
        } else {
            let report = services.sync.lastReport ?? SyncReport()
            content.text = report.added > 0 ? "+\(report.added)" : report.changed > 0 ? "~\(report.changed)" : "−\(report.removed)"
            content.title = Phrase.calendarsInSync(lang)
            content.detail = texts.synced(added: report.added, changed: report.changed, removed: report.removed)
        }
        return content
    }

    private func country() -> StateContent {
        guard case .known(let code, let address, let previous, _) = services.country.state else { return StateContent() }
        var content = StateContent(
            text: code, artMode: code + "~", lightColors: settings.lightsInFlagColors ? Flags.lightColors(code) : [Palette.white]
        )
        content.title = texts.country(code)
        content.detail = texts.countryDetail(previous: previous, address: address)
        return content
    }
}
