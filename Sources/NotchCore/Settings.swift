import HintCore
import IthildinKit
import LightCore
import SoundCore

public enum OpenMode: String, CaseIterable, Codable, Sendable {
    /// The panel opens when the pointer rests on the notch.
    case hover
    /// Hovering only answers, a click opens.
    case click
}

/// Everything the owner can change. The coding keys are short on purpose: they are the ones the settings are kept under.
/// Reading never fails: a missing, broken or impossible value becomes the default one.
public struct Settings: Codable, Equatable, Sendable {
    // General
    public var language = Lang.en
    public var launchesAtLogin = true

    // The notch
    public var opensOn = OpenMode.click
    public var hover = HoverEffect.grow
    /// 1, 1.5 or 2.
    public var thickness = 1.0
    /// 0…140, 70 is the usual glow.
    public var glow = 70.0
    /// 1 or 1.4.
    public var zoom = 1.0
    /// The icons hide over a full-screen app.
    public var hidesInFullScreen = true

    // Light
    public var burst = BurstEffect.rays
    /// Another one every time, for the states without a flash of their own.
    public var picksRandomBurst = false
    public var effects = EffectSettings()
    public var reach = Reach.edge
    /// Percent, 50…180.
    public var speed = 100.0
    public var hasShade = false

    // Sounds
    public var sounds = SoundSettings()

    /// The parts that show up in the notch.
    /// The sync writes to calendars, so nobody gets it unasked.
    public var enabledParts = Set(Part.allCases).subtracting([.mirror])

    // Claude Code
    public var opensWhenAsked = true
    /// During a meeting nothing is more important than the recording.
    public var quiet = true
    public var lightsUpWhenDone = true

    // Calendar
    public var calendarStyle = CalendarStyle.tape
    public var showsWork = true
    public var showsPersonal = true
    /// 5, 15 or 30 minutes.
    public var warnMinutes = 15
    public var keepsLastMinuteLit = true

    // Recorder
    public var offersToRecord = true
    public var asksWhenCallEnds = true
    public var writesSummary = true
    /// 7, 14, 30, 60, 90 or 0 for ever.
    public var keepAudioDays = 30
    /// Empty for the usual place.
    public var recordingsFolder = ""
    public var speechModel = SpeechModel.whisper
    /// Only for Apple's model: the identifier of a locale, empty for the language of the system.
    public var speechLanguage = ""

    // Sync
    /// Identifiers of calendars, empty until they are chosen.
    public var personalCalendarID = ""
    public var workCalendarID = ""
    public var mirrorsPersonalToWork = true
    public var mirrorsWorkToPersonal = true
    public var skipsAllDay = true
    public var skipsFree = true
    public var blockTitle = "Busy"
    /// The sync has been switched on, there are blocks with this title at work. The language does not rename them any more.
    public var keepsBlockTitle = false
    /// Words separated by commas.
    public var excludedWords = ""
    public var isSyncPaused = false

    // Hints. Their light and colour are among the effects.
    public var hints = HintSettings()

    public var shortcuts = ShortcutSettings()

    // Country
    public var tellsAboutCountry = true
    public var lightsInFlagColors = true
    public var showsFlagInMenuBar = true

    public init() {}

    public static let thicknesses = [1.0, 1.5, 2]
    public static let zooms = [1.0, 1.4]
    public static let warnings = [5, 15, 30]
    public static let audioDays = [7, 14, 30, 60, 90, 0]
    public static let glowRange = 0.0...140
    public static let speedRange = 50.0...180

    /// Changes the language, and with it the title of the blocks unless it has been written by hand: coworkers read it.
    public mutating func speak(_ new: Lang) {
        // An empty field stands for the name in the old language.
        blockTitle = !keepsBlockTitle && blockName == Phrase.busy(language) ? Phrase.busy(new) : blockName
        language = new
    }

    /// The look and the behaviour as they were at the first start. Whatever decides about recordings, calendars and the
    /// start of the Mac stays: a click for the looks must not delete a sound or write to a calendar.
    public mutating func reset() {
        let old = self
        self = Settings()
        launchesAtLogin = old.launchesAtLogin
        (keepAudioDays, recordingsFolder) = (old.keepAudioDays, old.recordingsFolder)
        (speechModel, speechLanguage) = (old.speechModel, old.speechLanguage)
        (personalCalendarID, workCalendarID, isSyncPaused) = (old.personalCalendarID, old.workCalendarID, old.isSyncPaused)
        (mirrorsPersonalToWork, mirrorsWorkToPersonal) = (old.mirrorsPersonalToWork, old.mirrorsWorkToPersonal)
        (skipsAllDay, skipsFree, excludedWords) = (old.skipsAllDay, old.skipsFree, old.excludedWords)
        (hints.mainFolder, hints.folders, hints.knowsProjects) = (old.hints.mainFolder, old.hints.folders, old.hints.knowsProjects)
        (hints.excludedProjects, hints.includedProjects) = (old.hints.excludedProjects, old.hints.includedProjects)
        if old.enabledParts.contains(.mirror) { enabledParts.insert(.mirror) }
        keepsBlockTitle = old.keepsBlockTitle
        if keepsBlockTitle || old.blockName != Phrase.busy(old.language) { blockTitle = old.blockName }
    }

    public var speechChoice: SpeechChoice { SpeechChoice(model: speechModel, language: speechLanguage) }

    /// The title of the blocks as coworkers see it. The field may be empty while it is being written.
    public var blockName: String { blockTitle.allSatisfy(\.isWhitespace) ? Phrase.busy(language) : blockTitle }

    /// What all the states have in common.
    public func light(reduceMotion: Bool) -> LightSettings {
        var light = LightSettings()
        light.thickness = thickness
        light.glow = glow / 70
        light.speed = speed / 100
        light.reach = reach
        light.hasShade = hasShade
        light.hover = hover
        light.reduceMotion = reduceMotion
        return light
    }

    // MARK: - Coding

    /// The names the settings are kept under. Others belong to another version.
    public static let keys = Set(CodingKeys.allCases.map(\.rawValue))

    enum CodingKeys: String, CodingKey, CaseIterable {
        case language = "lang", launchesAtLogin = "login"
        case opensOn = "open", hover = "hint", thickness = "th", glow, zoom, hidesInFullScreen = "fs"
        case burst = "fx_all", picksRandomBurst = "rnd", effects = "fx_states"
        case reach, speed, hasShade = "under", sounds
        case hasClaude = "on_claude", hasCalendar = "on_cal", hasMeeting = "on_meet", hasMirror = "on_mirror", hasFlag = "on_flag"
        case hasHints = "on_hint", hints, shortcuts = "keys"
        case opensWhenAsked = "askopen", quiet, lightsUpWhenDone = "donefx"
        case calendarStyle = "cal", showsWork = "job", showsPersonal = "own", warnMinutes = "warn", keepsLastMinuteLit = "last"
        case offersToRecord = "offer", asksWhenCallEnds = "askstop", writesSummary = "summ"
        case keepAudioDays = "keep", recordingsFolder = "folder", speechModel = "asr", speechLanguage = "asrlang"
        case personalCalendarID = "pers", workCalendarID = "corp", mirrorsPersonalToWork = "p2c", mirrorsWorkToPersonal = "c2p"
        case skipsAllDay = "allday", skipsFree = "free", blockTitle = "block", excludedWords = "excl", keepsBlockTitle = "blockset", isSyncPaused = "pause"
        case tellsAboutCountry = "fnote", lightsInFlagColors = "fcol", showsFlagInMenuBar = "ftray"
    }

    private static let partKeys: [(part: Part, isOn: CodingKeys)] = [
        (.claude, .hasClaude), (.cal, .hasCalendar), (.meet, .hasMeeting), (.mirror, .hasMirror), (.flag, .hasFlag),
        (.hint, .hasHints)
    ]

    public init(from decoder: any Decoder) throws {
        guard let box = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T, if isGood: (T) -> Bool = { _ in true }) {
            if let found = try? box.decode(T.self, forKey: key), isGood(found) { value = found }
        }
        read(.language, &language)
        read(.launchesAtLogin, &launchesAtLogin)
        read(.opensOn, &opensOn)
        read(.hover, &hover)
        read(.thickness, &thickness, if: Self.thicknesses.contains)
        read(.glow, &glow, if: Self.glowRange.contains)
        read(.zoom, &zoom, if: Self.zooms.contains)
        read(.hidesInFullScreen, &hidesInFullScreen)
        read(.burst, &burst)
        read(.picksRandomBurst, &picksRandomBurst)
        if box.contains(.effects) {
            read(.effects, &effects)
        } else if let old = try? decoder.container(keyedBy: EffectSettings.OldKey.self) {
            effects = EffectSettings(old: old, isRandom: picksRandomBurst)
        }
        read(.reach, &reach)
        read(.speed, &speed, if: Self.speedRange.contains)
        read(.hasShade, &hasShade)
        read(.sounds, &sounds)
        for keys in Self.partKeys {
            if let isOn = try? box.decode(Bool.self, forKey: keys.isOn) {
                if isOn { enabledParts.insert(keys.part) } else { enabledParts.remove(keys.part) }
            }
        }
        read(.opensWhenAsked, &opensWhenAsked)
        read(.quiet, &quiet)
        read(.lightsUpWhenDone, &lightsUpWhenDone)
        read(.calendarStyle, &calendarStyle)
        read(.showsWork, &showsWork)
        read(.showsPersonal, &showsPersonal)
        read(.warnMinutes, &warnMinutes, if: Self.warnings.contains)
        read(.keepsLastMinuteLit, &keepsLastMinuteLit)
        read(.offersToRecord, &offersToRecord)
        read(.asksWhenCallEnds, &asksWhenCallEnds)
        read(.writesSummary, &writesSummary)
        read(.keepAudioDays, &keepAudioDays, if: Self.audioDays.contains)
        read(.recordingsFolder, &recordingsFolder)
        read(.speechModel, &speechModel)
        read(.speechLanguage, &speechLanguage)
        read(.personalCalendarID, &personalCalendarID)
        read(.workCalendarID, &workCalendarID)
        read(.mirrorsPersonalToWork, &mirrorsPersonalToWork)
        read(.mirrorsWorkToPersonal, &mirrorsWorkToPersonal)
        read(.skipsAllDay, &skipsAllDay)
        read(.skipsFree, &skipsFree)
        read(.keepsBlockTitle, &keepsBlockTitle)
        read(.blockTitle, &blockTitle)
        blockTitle = blockName
        read(.excludedWords, &excludedWords)
        read(.isSyncPaused, &isSyncPaused)
        read(.hints, &hints)
        if box.contains(.shortcuts) {
            read(.shortcuts, &shortcuts)
        } else if let old = try? box.nestedContainer(keyedBy: ShortcutSettings.OldKey.self, forKey: .hints) {
            shortcuts = ShortcutSettings(old: old)
        }
        read(.tellsAboutCountry, &tellsAboutCountry)
        read(.lightsInFlagColors, &lightsInFlagColors)
        read(.showsFlagInMenuBar, &showsFlagInMenuBar)
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(language, forKey: .language)
        try box.encode(launchesAtLogin, forKey: .launchesAtLogin)
        try box.encode(opensOn, forKey: .opensOn)
        try box.encode(hover, forKey: .hover)
        try box.encode(thickness, forKey: .thickness)
        try box.encode(glow, forKey: .glow)
        try box.encode(zoom, forKey: .zoom)
        try box.encode(hidesInFullScreen, forKey: .hidesInFullScreen)
        try box.encode(burst, forKey: .burst)
        try box.encode(picksRandomBurst, forKey: .picksRandomBurst)
        try box.encode(effects, forKey: .effects)
        try box.encode(reach, forKey: .reach)
        try box.encode(speed, forKey: .speed)
        try box.encode(hasShade, forKey: .hasShade)
        try box.encode(sounds, forKey: .sounds)
        for keys in Self.partKeys {
            try box.encode(enabledParts.contains(keys.part), forKey: keys.isOn)
        }
        try box.encode(opensWhenAsked, forKey: .opensWhenAsked)
        try box.encode(quiet, forKey: .quiet)
        try box.encode(lightsUpWhenDone, forKey: .lightsUpWhenDone)
        try box.encode(calendarStyle, forKey: .calendarStyle)
        try box.encode(showsWork, forKey: .showsWork)
        try box.encode(showsPersonal, forKey: .showsPersonal)
        try box.encode(warnMinutes, forKey: .warnMinutes)
        try box.encode(keepsLastMinuteLit, forKey: .keepsLastMinuteLit)
        try box.encode(offersToRecord, forKey: .offersToRecord)
        try box.encode(asksWhenCallEnds, forKey: .asksWhenCallEnds)
        try box.encode(writesSummary, forKey: .writesSummary)
        try box.encode(keepAudioDays, forKey: .keepAudioDays)
        try box.encode(recordingsFolder, forKey: .recordingsFolder)
        try box.encode(speechModel, forKey: .speechModel)
        try box.encode(speechLanguage, forKey: .speechLanguage)
        try box.encode(personalCalendarID, forKey: .personalCalendarID)
        try box.encode(workCalendarID, forKey: .workCalendarID)
        try box.encode(mirrorsPersonalToWork, forKey: .mirrorsPersonalToWork)
        try box.encode(mirrorsWorkToPersonal, forKey: .mirrorsWorkToPersonal)
        try box.encode(skipsAllDay, forKey: .skipsAllDay)
        try box.encode(skipsFree, forKey: .skipsFree)
        try box.encode(blockName, forKey: .blockTitle)
        try box.encode(keepsBlockTitle, forKey: .keepsBlockTitle)
        try box.encode(excludedWords, forKey: .excludedWords)
        try box.encode(isSyncPaused, forKey: .isSyncPaused)
        try box.encode(hints, forKey: .hints)
        try box.encode(shortcuts, forKey: .shortcuts)
        try box.encode(tellsAboutCountry, forKey: .tellsAboutCountry)
        try box.encode(lightsInFlagColors, forKey: .lightsInFlagColors)
        try box.encode(showsFlagInMenuBar, forKey: .showsFlagInMenuBar)
    }
}
