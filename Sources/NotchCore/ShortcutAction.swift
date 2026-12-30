import IthildinKit

/// Everything the owner can do with a shortcut. The names are those the settings are kept under.
public enum ShortcutAction: String, CaseIterable, Sendable {
    // Hints
    case hints, microphone = "mic", ask, mode, clear, pin
    // Recording
    case record = "rec", keep, decline, summary = "summ", transcript = "text", transcribe, later, cutOff = "cut"
    // The notch
    case panel, settings, sounds, quit
    // Calendar
    case join, here, dayBack = "back", dayForward = "forward", today, sync
    // Claude Code
    case session, allow, deny
    // The parts on and off
    case turnClaude = "on_claude", turnCalendar = "on_cal", turnRecorder = "on_meet", turnSync = "on_mirror", turnCountry = "on_flag"
    case turnHints = "on_hint"

    public enum Group: CaseIterable, Sendable {
        case hints, recording, notch, calendar, claude, parts

        public var title: Phrase {
            switch self {
            case .hints: .hints
            case .recording: .recordingPart
            case .notch: .notch
            case .calendar: .calendar
            case .claude: .claudeCode
            case .parts: .partsOnAndOff
            }
        }

        public var actions: [ShortcutAction] { ShortcutAction.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .hints, .microphone, .ask, .mode, .clear, .pin: .hints
        case .record, .keep, .decline, .summary, .transcript, .transcribe, .later, .cutOff: .recording
        case .panel, .settings, .sounds, .quit: .notch
        case .join, .here, .dayBack, .dayForward, .today, .sync: .calendar
        case .session, .allow, .deny: .claude
        case .turnClaude, .turnCalendar, .turnRecorder, .turnSync, .turnCountry, .turnHints: .parts
        }
    }

    /// While this part is switched off the shortcut does nothing.
    public var part: Part? {
        switch group {
        case .hints: .hint
        case .recording: .meet
        case .calendar: self == .sync ? .mirror : .cal
        case .claude: .claude
        case .notch, .parts: nil
        }
    }

    /// The part it switches on or off.
    public var turns: Part? {
        switch self {
        case .turnClaude: .claude
        case .turnCalendar: .cal
        case .turnRecorder: .meet
        case .turnSync: .mirror
        case .turnCountry: .flag
        case .turnHints: .hint
        default: nil
        }
    }

    /// ⌃⌥ with the first letter of an English word, and ⇧ for what is next to it. Programs that arrange windows have
    /// D, F, G, E, T, U, I, J, K, C, the arrows, ↩ and ⌫ with ⌃⌥, so these are not taken without ⇧. The keys are those of the
    /// American layout, by their places.
    public var usual: HotKey? {
        func key(_ code: Int, _ more: Int = 0) -> HotKey { HotKey(code: code, mods: HotKey.control | HotKey.option | more) }
        return switch self {
        case .hints: key(4) // H
        case .microphone: key(46) // M
        case .ask: key(0) // A
        case .mode: key(13) // W
        case .clear: key(7) // X
        case .pin: key(35) // P
        case .record: key(15) // R
        case .keep: key(15, HotKey.shift) // R
        case .summary: key(1) // S
        case .transcript: key(1, HotKey.shift) // S
        case .panel: key(45) // N
        case .settings: key(43) // ,
        case .sounds: key(12) // Q
        case .join: key(9) // V
        case .dayBack: key(33) // [
        case .dayForward: key(30) // ]
        case .sync: key(16) // Y
        case .session: key(31) // O
        case .allow: key(0, HotKey.shift) // A
        case .deny: key(2, HotKey.shift) // D
        case .decline, .transcribe, .later, .cutOff, .quit, .here, .today: nil
        case .turnClaude, .turnCalendar, .turnRecorder, .turnSync, .turnCountry, .turnHints: nil
        }
    }

    private static let texts: [ShortcutAction: (title: Phrase, note: Phrase)] = [
        .hints: (.keyHints, .keyHintsNote), .microphone: (.keyMicrophone, .hotKeyNote), .ask: (.keyAsk, .keyAskNote),
        .mode: (.keyMode, .keyModeNote), .clear: (.keyClear, .keyClearNote), .pin: (.keyPin, .keyPinNote),
        .record: (.keyRecord, .keyRecordNote), .keep: (.keyKeep, .keyKeepNote), .decline: (.keyDecline, .keyDeclineNote),
        .summary: (.keySummary, .keySummaryNote), .transcript: (.keyTranscript, .keyTranscriptNote),
        .transcribe: (.keyTranscribe, .keyTranscribeNote), .later: (.keyLater, .keyLaterNote), .cutOff: (.keyCutOff, .keyCutOffNote),
        .panel: (.keyPanel, .keyPanelNote), .settings: (.settings, .keySettingsNote), .sounds: (.keySounds, .keySoundsNote),
        .quit: (.keyQuit, .keyQuitNote),
        .join: (.keyJoin, .keyJoinNote), .here: (.keyHere, .keyHereNote), .dayBack: (.keyDayBack, .keyDayNote),
        .dayForward: (.keyDayForward, .keyDayNote), .today: (.today, .keyTodayNote), .sync: (.syncNow, .keySyncNote),
        .session: (.keySession, .keySessionNote), .allow: (.keyAllow, .keyAnswerNote), .deny: (.keyDeny, .keyAnswerNote)
    ]
    private static let parts: [Part: Phrase] = [
        .claude: .claudeCode, .cal: .calendar, .meet: .meetingRecorder, .mirror: .calendarSync, .flag: .country, .hint: .hints
    ]

    public func title(_ lang: Lang) -> String {
        if let part = turns.flatMap({ Self.parts[$0] }) { return Phrase.keyPart(lang) + ": " + part(lang) }
        return Self.texts[self]?.title(lang) ?? rawValue
    }

    public func note(_ lang: Lang) -> String { (Self.texts[self]?.note ?? .keyPartNote)(lang) }
}
