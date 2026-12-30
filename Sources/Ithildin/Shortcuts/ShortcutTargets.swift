import CalendarCore
import Foundation
import NotchCore

/// What the shortcuts would press right now. The plates beside the buttons say the same.
extension ContentBuilder {
    /// The button in the notch a shortcut stands for. Nil when there is none now, or it is no such button.
    func target(of shortcut: ShortcutAction) -> StateAction? {
        if let part = shortcut.part, !settings.enabledParts.contains(part) { return nil }
        let recorder = services.recorder
        func button(_ id: StateID, _ isIt: (StateAction) -> Bool) -> StateAction? {
            services.states.active.contains(id) ? content(of: id).buttons.map(\.action).first(where: isIt) : nil
        }
        switch shortcut {
        case .record: return recording
        case .keep: return button(.stop) { $0 == .keepRecording }
        case .decline: return recorder.phase == .offering && settings.offersToRecord ? .notNow : nil
        case .summary: return last { if case .openSummary = $0 { true } else { false } }
        case .transcript: return last { if case .openTranscript = $0 { true } else { false } }
        case .transcribe: return last { if case .transcribe = $0 { true } else { false } }
        case .later: return button(.ready) { $0 == .later }
        case .cutOff: return recorder.cutOffNote == nil ? nil : .dismissCutOff
        case .join: return nearestCall?.link.map { .openLink($0.url.absoluteString) }
        case .here: return button(.begun) { if case .alreadyHere = $0 { true } else { false } }
        case .session: return session
        case .allow: return button(.ask) { if case .allow = $0 { true } else { false } }
        case .deny: return button(.ask) { if case .deny = $0 { true } else { false } }
        default: return nil
        }
    }

    private var recording: StateAction? {
        switch services.recorder.phase {
        case .recording, .askingStop: .stopRecording
        case .offering, .inCall: .record
        case .idle, .noPermission: recorder?.button.action
        case .standby: nil
        }
    }

    /// A button of the newest recording. Like the list in the panel it is not there during a call.
    private func last(_ isIt: (StateAction) -> Bool) -> StateAction? { newest(1).shown.first?.buttons.map(\.action).first(where: isIt) }

    /// The one that is on or begins within a quarter of an hour. Of several the one whose beginning is nearest: whoever has sat
    /// in a meeting for an hour wants to get to the next one.
    var nearestCall: DayEvent? {
        let now = services.states.now, today = schedule(dayOffset: 0), soon = 0.0...15 * 60
        func seconds(_ event: DayEvent, _ day: Int) -> Double {
            event.begins.map { $0.timeIntervalSince(now) } ?? Double(time.seconds(until: event.start + 1440 * day))
        }
        var found = today.events.map { (event: $0, left: seconds($0, 0)) }.filter { today.isNow($0.event) || soon.contains($0.left) }
        // The first ones after midnight.
        if time.minute >= 1440 - 15 {
            found += schedule(dayOffset: 1).events.map { (event: $0, left: seconds($0, 1)) }.filter { soon.contains($0.left) }
        }
        return found.filter { $0.event.link?.isCall == true }.min { abs($0.left) < abs($1.left) }?.event
    }

    /// One that waits for an answer comes first. If its program is not known, nothing else is opened instead of it.
    private var session: StateAction? {
        let own = sessions.filter { !$0.isBackground }
        let finished = own.filter { [.done, .idle].contains(Self.state(of: $0.status)) && $0.workedAt != nil }
            .max { ($0.workedAt ?? .distantPast) < ($1.workedAt ?? .distantPast) }
        return (own.first { Self.state(of: $0.status) == .ask } ?? finished).flatMap(open)?.action
    }

    /// The shortcuts as they are written beside the buttons. Looked for is only what several buttons may stand for,
    /// and the recording: its buttons may be there when the shortcut has nothing to do.
    var shortcutTips: ShortcutTips {
        let keys = settings.shortcuts.active
        var buttons: [StateAction: ShortcutAction] = [:]
        for action in [ShortcutAction.record, .decline, .session, .join, .summary, .transcript, .transcribe] where keys[action] != nil {
            if let target = target(of: action) { buttons[target] = action }
        }
        return ShortcutTips(lang: settings.language, keys: keys, buttons: buttons)
    }
}
