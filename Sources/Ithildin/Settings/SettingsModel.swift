import AppKit
import CalendarCore
import ClaudeCore
import CountryCore
import HintCore
import IthildinKit
import LightCore
import NotchCore
import PixelCore
import RecorderCore
import SoundCore
import SyncCore

/// The pages of the settings. The names are those of the mock-up, `--settings` takes them.
enum SettingsSection: String, CaseIterable, Sendable {
    case general = "gen", notch, effects = "fx", sounds, calendar = "cal", recorder = "meet", hints = "hint", sync = "mirror", country = "flag", claude, shortcuts = "keys"

    var title: Phrase {
        switch self {
        case .general: .general
        case .notch: .notch
        case .effects: .effects
        case .sounds: .sounds
        case .calendar: .calendar
        case .recorder: .meetingRecorder
        case .hints: .hints
        case .sync: .calendarSync
        case .country: .country
        case .claude: .claudeCode
        case .shortcuts: .shortcuts
        }
    }

    var icon: SettingsIcon {
        switch self {
        case .general: .gear
        case .notch: .notch
        case .effects: .spark
        case .sounds: .sound
        case .calendar: .calendar
        case .recorder: .microphone
        case .hints: .question
        case .sync: .sync
        case .country: .globe
        case .claude: .terminal
        case .shortcuts: .keyboard
        }
    }
}

/// What the page of effects is about: everything, or one state of the notch.
enum EffectTab: Hashable, CaseIterable, Sendable {
    case all
    case state(StateID)

    static let allCases: [EffectTab] = [.all] + StateID.allCases.filter { $0 != .idle && $0 != .hear }.map(EffectTab.state)
    /// As they stand on the page.
    static let columns: [[Part]] = [[.claude, .flag], [.cal, .mirror, .hint], [.meet]]
    static let icon = 15.0, padding = 6.0, gap = 6.0, margin = 8.0

    static func states(of part: Part) -> [StateID] { StateID.allCases.filter { $0.spec.part == part && $0 != .hear } }

    static func group(_ part: Part) -> Phrase {
        switch part {
        case .claude: .claudeCode
        case .cal: .calendar
        case .meet: .recordingPart
        case .mirror: .effectSync
        case .flag: .country
        case .hint: .hints
        }
    }

    /// For the command line.
    var id: String { if case .state(let state) = self { state.rawValue } else { "all" } }

    var group: Phrase? { if case .state(let state) = self { state.spec.part.map(Self.group) } else { nil } }

    /// Short, its group stands above it.
    var title: Phrase {
        guard case .state(let state) = self else { return .allEvents }
        return switch state {
        case .done: .effectDone
        case .last: .soundLast
        case .begun: .soundBegun
        case .also: .effectAlso
        case .offer: .soundOffer
        case .rec: .effectRecording
        case .call: .effectCall
        case .trans: .effectTranscribing
        case .sync: .effectSyncing
        case .synced: .done
        case .hint: .lightOfTheNotch
        default: state.name
        }
    }

    /// For VoiceOver, with the group.
    func name(_ lang: Lang) -> String { (group.map { $0(lang) + ": " } ?? "") + title(lang) }
}

/// Why a shortcut does not work, or was not taken.
enum ShortcutProblem: Equatable {
    /// These keys belong to the programs.
    case tooCommon
    case used(ShortcutAction)
    case ofSystem, taken

    func text(_ lang: Lang) -> String {
        switch self {
        case .tooCommon: Phrase.hotKeyTooCommon(lang)
        case .used(let action): Phrase.hotKeyUsed(lang) + " " + action.title(lang)
        case .ofSystem: Phrase.hotKeyOfSystem(lang)
        case .taken: Phrase.hotKeyTaken(lang)
        }
    }
}

/// What the system says about shortcuts. Nothing in the demo, the pictures and the measurements.
@MainActor
struct ShortcutKeys {
    var isFree: (HotKey) -> Bool = { _ in true }
    /// Those macOS uses itself.
    var ofSystem: () -> Set<HotKey> = { [] }
    var refused: () -> Set<ShortcutAction> = { [] }
    /// The old ones must not work while another one is taken.
    var pause: (Bool) -> Void = { _ in }
    /// Another program may have left its shortcut meanwhile.
    var tryAgain: () -> Void = {}
}

/// The state of the window and everything its controls do.
@MainActor @Observable
final class SettingsModel {
    /// What the services say, as plain values: the pages are drawn again only when something is different.
    struct Facts: Equatable {
        var isDemo = false
        var hasNotch = true
        var login = LoginState.off, loginProblem: String?
        var calendarAccess = AccessState.unknown, soundAccess = AccessState.unknown, lacksOnlyCallAudio = false
        var hasCalendar = false, hasRecorder = false, hasSync = false, hasClaude = false, hasLogin = false, hasCountry = false, hasHints = false
        var personal: [CalendarChoice] = [], work: [CalendarChoice] = []
        var recent: [RecordingRow] = []
        var now = Date.distantPast, calendar = Calendar.current
        var usualFolder = ""
        var isBusyRecording = false
        var hooks = HookStatus.notInstalled
        var country: String?
        var recorderTakeover, syncTakeover: Takeover?
        var recorderNote: Phrase?
        /// Those that can work here.
        var speechModels: Set<SpeechModel> = [], speechLanguages: [String] = []
        var speechFiles: [SpeechModel: SpeechFilesState] = [:]
        var takeoverPlan: RecorderTakeoverPlan?
        var dryRun: SyncReport?
        /// The copies that can be removed, and those the sync does not touch, as they are on the page.
        var mirrored: [SyncCopy]?, leftCopies: [SyncCopy] = [], otherCount = 0
        var removal: Removal?
        var syncState = SyncState.notConfigured
        var syncProblem: String?
        var lastSync: SyncReport?
        var otherCountryProgram: String?
        var hintProjects: [HintProject] = [], indexedFiles: Int?
        /// Of those that are chosen or usual.
        var shortcutProblems: [ShortcutAction: ShortcutProblem] = [:]
    }

    /// The answer to a button, under the buttons of the page. Any other click takes it away.
    enum Notice: Equatable {
        case dryRun, askRemoval, removing, removed, askTakeover, askRecorderTakeover, synced
        case hooks(backup: String?)
        case failed(String)
    }

    private(set) var settings: Settings
    private(set) var facts = Facts()
    private(set) var section = SettingsSection.general
    var tab = EffectTab.all
    var search = ""
    private(set) var notice: Notice?
    /// How often the effects were put back.
    private(set) var restores = 0
    /// The flag that is being tried, instead of the one of the real country.
    private(set) var triedCountry: String?

    /// Asks for a folder. The answer comes later or not at all.
    @ObservationIgnored var askForFolder: (@escaping (String) -> Void) -> Void = { _ in }

    @ObservationIgnored var keys = ShortcutKeys()
    /// Those of macOS as they were when the page or the window was opened.
    @ObservationIgnored private var keysOfSystem: Set<HotKey> = []
    /// The shortcut of this one is being taken: the next keys are for it.
    private(set) var takenFor: ShortcutAction?
    /// Why the last one was not taken.
    private(set) var refusal: (action: ShortcutAction, problem: ShortcutProblem)?

    @ObservationIgnored var openPage: (URL) -> Void = { _ in }

    /// Whether there is a screen to show anything on.
    @ObservationIgnored var hasNotch: () -> Bool = { true }

    /// What is heard on the page of the sounds.
    let board: SoundBoard

    @ObservationIgnored private let island: IslandModel
    @ObservationIgnored private let preview: NotchPreview?

    init(island: IslandModel, preview: NotchPreview? = nil, player: any SoundPlaying = NoSound()) {
        board = SoundBoard(player: player)
        self.island = island
        self.preview = preview
        settings = island.settings
        refresh()
    }

    var lang: Lang { settings.language }
    var texts: Formatters { Formatters(lang) }
    var country: String? { triedCountry ?? facts.country }
    private var services: Services { island.services }

    /// The services have changed, or the settings have.
    func refresh() {
        if settings != island.settings { settings = island.settings }
        var new = Facts(isDemo: services.isDemo, hasNotch: hasNotch())
        (new.login, new.loginProblem) = (services.login.loginState, services.login.loginProblem)
        new.lacksOnlyCallAudio = services.recorder.lacksOnlyCallAudio
        (new.calendarAccess, new.soundAccess) = (services.calendar.access, services.recorder.soundAccess)
        (new.hasCalendar, new.hasRecorder, new.hasSync) = (services.calendar.isReady, services.recorder.isReady, services.sync.isReady)
        (new.hasClaude, new.hasLogin, new.hasCountry) = (services.claude.isReady, services.login.isReady, services.country.isReady)
        // One calendar cannot be both.
        new.personal = services.calendar.choices(for: .personal).filter { $0.id != settings.workCalendarID }
        new.work = services.calendar.choices(for: .work).filter { $0.id != settings.personalCalendarID }
        new.recent = Array(services.recorder.recent.prefix(Self.recentLimit))
        // Only the day matters here, a new second must not draw the page again.
        new.calendar = services.states.calendar
        new.now = new.calendar.startOfDay(for: services.states.now)
        new.usualFolder = services.recorder.usualFolder
        switch services.recorder.phase {
        case .recording, .askingStop: new.isBusyRecording = true
        default: break
        }
        new.hooks = services.claude.hookStatus
        if case .known(let code, _, _, _) = services.country.state { new.country = code }
        (new.recorderTakeover, new.syncTakeover) = (services.recorder.recorderTakeover, services.sync.syncTakeover)
        new.recorderNote = services.recorder.recordingTrouble ?? services.recorder.recorderNote
        new.speechModels = Set(SpeechModel.allCases.filter(services.recorder.canTranscribe))
        for model in SpeechModel.allCases { new.speechFiles[model] = services.recorder.speechFiles(of: model) }
        new.speechLanguages = services.recorder.speechLanguages
        new.takeoverPlan = services.recorder.takeoverPlan
        (new.dryRun, new.mirrored) = (services.sync.dryRunReport, services.sync.mirrored)
        (new.leftCopies, new.otherCount, new.removal) = (services.sync.leftCopies, services.sync.otherCount, services.sync.removal)
        (new.syncState, new.syncProblem, new.lastSync) = (services.sync.state, services.sync.problem, services.sync.lastReport)
        // How far it has come is only for the notch.
        if case .running = new.syncState { new.syncState = .running(done: 0, total: 0) }
        new.otherCountryProgram = services.country.otherProgram
        new.hasHints = services.hints.isReady
        (new.hintProjects, new.indexedFiles) = (services.hints.projects, services.hints.indexedFiles)
        if section == .shortcuts { new.shortcutProblems = shortcutProblems() }
        if new != facts { facts = new }
        if notice == .removing && facts.removal != nil { notice = .removed }
    }

    private static let recentLimit = 5

    // MARK: - Moving around

    /// The hints have no page until there is something behind them.
    var sections: [SettingsSection] { SettingsSection.allCases.filter { $0 != .hints || facts.hasHints } }

    func open(_ section: SettingsSection) {
        if section == self.section || !sections.contains(section) { return }
        self.section = section
        if section == .hints { services.hints.lookForProjects() }
        endTrial()
        if section == .shortcuts { lookAtShortcuts() }
    }

    /// The window comes to the front. Other programs may have written to the settings of Claude Code, and the owner may be
    /// coming back from the settings of the system.
    func windowOpened() {
        services.claude.readHookStatus()
        services.login.readLoginState()
        if section == .hints { services.hints.lookForProjects() }
        if section == .shortcuts { lookAtShortcuts() } else { refresh() }
    }

    /// The window has been closed or put away.
    func endTrial() {
        endShortcut()
        refusal = nil
        notice = nil
        triedCountry = nil
        board.stop()
        preview?.end()
    }

    /// The window is behind another one or hidden.
    func windowLeft() {
        // Nobody would press the keys any more, and all the shortcuts wait for them.
        endShortcut()
        preview?.endLight()
    }

    func select(_ tab: EffectTab) {
        if tab == self.tab { return }
        self.tab = tab
        // What was tried belongs to another one.
        preview?.end()
    }

    // MARK: - Settings

    func change(_ edit: (inout Settings) -> Void) {
        notice = nil
        var new = settings
        edit(&new)
        if new == settings { return }
        settings = new
        island.settings = new
        refresh()
    }

    func setLanguage(_ lang: Lang) { change { $0.speak(lang) } }

    /// The setting keeps only the wish, the switch shows what the system says.
    func setLaunchesAtLogin(_ isOn: Bool) {
        change { $0.launchesAtLogin = isOn }
        services.login.setLaunchesAtLogin(isOn)
    }

    func openLoginSettings() { services.login.openLoginSettings() }

    func reset() { change { $0.reset() } }

    func setOpening(_ mode: OpenMode) {
        change { $0.opensOn = mode }
        preview?.show(.hint)
    }

    func select(_ hover: HoverEffect) {
        change { $0.hover = hover }
        preview?.show(.hint)
    }

    /// The line and its glow cannot be judged on a dark notch.
    func changeLight(_ edit: (inout Settings) -> Void) {
        change(edit)
        if island.shown.states.active.allSatisfy({ $0 == .idle }) { preview?.show(.light(.work)) }
    }

    // MARK: - Effects

    /// The flash of all events.
    func select(_ burst: BurstEffect) {
        change { ($0.burst, $0.picksRandomBurst) = (burst, false) }
        preview?.show(.flash(burst, [Palette.blue, Palette.white, Palette.teal]))
    }

    /// Nil: as it is meant to be.
    func setBurst(_ burst: OwnBurst?, of state: StateID) {
        change { $0.effects[state].burst = burst }
        tryBurst(of: state)
    }

    /// Nil: as it is meant to be. `tries`: whether the notch shows it.
    func setBurstColor(_ color: RGBA?, of state: StateID, tries: Bool = true) {
        change { $0.effects[state].burstColor = color }
        if !tries { return }
        // The outline of news has this colour too, also when they come without a flash.
        if !state.lasts && settings.burstCount(of: state) == 0 { preview?.show(.light(state)) } else { tryBurst(of: state) }
    }

    private func tryBurst(of state: StateID) {
        guard settings.shows(state), let effect = settings.burst(of: state) else { preview?.end(); return }
        preview?.show(.flash(effect, burstColors(of: state)))
    }

    /// Nil: as it is meant to be.
    func setLight(_ light: LastingLight?, of state: StateID) {
        change { $0.effects[state].light = light }
        preview?.show(.light(state))
    }

    /// Nil: as it is meant to be.
    func setLightColor(_ color: RGBA?, of state: StateID, tries: Bool = true) {
        change { $0.effects[state].lightColor = color }
        if tries { preview?.show(.light(state)) }
    }

    func burstColors(of state: StateID) -> [RGBA] { settings.effects[state].burstColor.map { [$0] } ?? usualColors(of: state) }
    func lightColors(of state: StateID) -> [RGBA] { settings.effects[state].lightColor.map { [$0] } ?? usualColors(of: state) }

    /// What the light of a state looks like until another colour is chosen.
    func usualColors(of state: StateID) -> [RGBA] {
        state.spec.part == .hint ? [Palette.hint] : state == .flag && settings.lightsInFlagColors ? Flags.lightColors(country ?? "NL") : [state.spec.color]
    }

    func isChanged(_ tab: EffectTab) -> Bool {
        switch tab {
        case .all: settings.burst != Settings().burst || settings.picksRandomBurst
        // Their colour is on their own page.
        case .state(.hint): settings.effects[.hint].light != nil
        case .state(let state): settings.effects[state] != EffectSettings.Choice()
        }
    }

    /// Only what is on the page now, and what is still being typed there.
    func restoreEffects() {
        restores += 1
        change {
            switch tab {
            case .all: ($0.burst, $0.picksRandomBurst) = (Settings().burst, false)
            case .state(.hint): $0.effects[.hint].light = nil
            case .state(let state): $0.effects[state] = EffectSettings.Choice()
            }
        }
        preview?.end()
    }

    /// Another setting is stronger than what is chosen here.
    func whyDark(_ state: StateID) -> Phrase? {
        switch state {
        case .done where !settings.lightsUpWhenDone: .offInClaudeCode
        case .last, .begun: settings.keepsLastMinuteLit ? nil : .offInCalendar
        default: nil
        }
    }

    func select(_ style: CalendarStyle) {
        change { $0.calendarStyle = style }
        preview?.show(.calendar)
    }

    func set(_ part: Part, isOn: Bool) {
        change { if isOn { $0.enabledParts.insert(part) } else { $0.enabledParts.remove(part) } }
    }

    func tryCountry(_ code: String) {
        notice = nil
        triedCountry = code
        preview?.show(.country(code))
    }

    func tryOut(_ trial: NotchPreview.Trial) {
        notice = nil
        preview?.show(trial)
    }

    // MARK: - Services

    func allowCalendars() { services.calendar.requestAccess() }
    func allowSound() { services.recorder.requestSoundAccess() }

    func chooseFolder() {
        notice = nil
        askForFolder { [weak self] path in self?.change { $0.recordingsFolder = path } }
    }

    /// "Movies/MeetingReporter" for a folder in the home of the owner.
    var folderTitle: String {
        let path = settings.recordingsFolder.isEmpty ? facts.usualFolder : settings.recordingsFolder, home = NSHomeDirectory() + "/"
        guard path.hasPrefix(home) else { return path }
        var parts = path.dropFirst(home.count).split(separator: "/").map(String.init)
        if parts.first == "Movies" { parts[0] = Phrase.moviesFolder(lang) }
        return parts.joined(separator: "/")
    }

    // MARK: - Hints

    /// "~/Projects/moon-base"
    func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    func chooseMainFolder() {
        notice = nil
        askForFolder { [weak self] path in self?.change { $0.hints.mainFolder = path } }
    }

    func addHintFolder() {
        notice = nil
        askForFolder { [weak self] path in self?.change { if !$0.hints.folders.contains(path) { $0.hints.folders.append(path) } } }
    }

    /// As the owner has chosen it. What he has not touched is as the service says.
    func isOn(_ project: HintProject) -> Bool {
        if settings.hints.excludedProjects.contains(project.path) { return false }
        return settings.hints.includedProjects.contains(project.path) || !project.isTooWide
    }

    func set(_ project: HintProject, isOn: Bool) {
        change {
            $0.hints.excludedProjects.removeAll { $0 == project.path }
            $0.hints.includedProjects.removeAll { $0 == project.path }
            if isOn == project.isTooWide {
                if isOn { $0.hints.includedProjects.append(project.path) } else { $0.hints.excludedProjects.append(project.path) }
            }
        }
    }

    // MARK: - Shortcuts

    /// Those of the system are changed in another window, so it is enough to look when the owner comes back.
    private func lookAtShortcuts() {
        keysOfSystem = keys.ofSystem()
        keys.tryAgain()
        refresh()
    }

    private func shortcutProblems() -> [ShortcutAction: ShortcutProblem] {
        let refused = keys.refused(), ofSystem = keysOfSystem
        return settings.shortcuts.active.compactMapValues { ofSystem.contains($0) ? .ofSystem : nil }
            .merging(refused.map { ($0, .taken) }) { system, _ in system }
    }

    /// What stands under a row.
    func shortcutProblem(_ action: ShortcutAction) -> ShortcutProblem? {
        refusal.flatMap { $0.action == action ? $0.problem : nil } ?? facts.shortcutProblems[action]
    }

    func beginShortcut(_ action: ShortcutAction) {
        refusal = nil
        takenFor = action
        keys.pause(true)
    }

    /// Nil: whichever it is.
    func endShortcut(_ action: ShortcutAction? = nil) {
        // Another field may have taken over already.
        guard let takenFor, action == nil || action == takenFor else { return }
        self.takenFor = nil
        keys.pause(false)
    }

    /// Nil: none. One that would not work is not taken, the old one stays.
    func setShortcut(_ key: HotKey?, for action: ShortcutAction) {
        refusal = key.flatMap { problem($0, for: action) }.map { (action, $0) }
        endShortcut()
        if refusal == nil { change { $0.shortcuts.set(key, for: action) } }
        refresh()
    }

    private func problem(_ key: HotKey, for action: ShortcutAction) -> ShortcutProblem? {
        if let owner = settings.shortcuts.owner(of: key, besides: action) { return .used(owner) }
        return keysOfSystem.contains(key) ? .ofSystem : keys.isFree(key) ? nil : .taken
    }

    func refuseShortcut(for action: ShortcutAction) { refusal = (action, .tooCommon) }

    func restoreShortcuts() {
        endShortcut()
        refusal = nil
        change { $0.shortcuts = ShortcutSettings() }
    }

    /// Its light is chosen among the others.
    func openHintEffects() {
        open(.effects)
        select(.state(.hint))
    }

    func openFolder() { services.recorder.openFolder() }
    func bringSpeechFiles() { services.recorder.bringSpeechFiles() }
    func loadSpeechLanguages() { services.recorder.loadSpeechLanguages() }
    func openComparison() { openPage(lang == .ru ? AboutInfo.comparisonInRussian : AboutInfo.comparison) }
    func openSummary(_ id: String) { island.read(.summary, of: id, from: services.recorder) }
    func openTranscript(_ id: String) { island.read(.transcript, of: id, from: services.recorder) }

    /// The real recorder works on the real notch.
    private func makeRoom() {
        notice = nil
        preview?.end()
    }

    func transcribe(_ id: String) {
        makeRoom()
        services.recorder.transcribe(id)
    }

    func startRecording() {
        makeRoom()
        services.recorder.start()
    }

    func stopRecording() {
        makeRoom()
        services.recorder.stop()
    }

    /// The owner has seen for how long sound is kept and what is older.
    var isSureOfRecorderTakeover: Bool { notice == .askRecorderTakeover && facts.takeoverPlan != nil }

    /// Looks first at the settings of Meeting Reporter as they are now.
    func takeOverRecording() {
        if notice == .askRecorderTakeover {
            // Not before it is known what will happen. If that has changed, the answer to this is another question.
            if facts.takeoverPlan != nil { services.recorder.takeOverRecording() }
            if facts.recorderTakeover == nil { notice = nil }
        } else {
            notice = .askRecorderTakeover
            services.recorder.planTakeover()
        }
    }

    func syncNow() {
        makeRoom()
        services.sync.syncNow(dryRun: false)
        notice = .synced
    }

    func dryRun() {
        services.sync.syncNow(dryRun: true)
        notice = .dryRun
    }

    /// Asks first.
    func removeMirrored() {
        guard notice == .askRemoval else {
            services.sync.findMirrored()
            return notice = .askRemoval
        }
        // Not before they are on the page.
        guard let copies = facts.mirrored, !copies.isEmpty else { return }
        // Or the next pass would bring them back.
        let wasPaused = settings.isSyncPaused
        change { $0.isSyncPaused = true }
        if services.sync.remove(copies) {
            notice = .removing
            refresh()
        } else {
            change { $0.isSyncPaused = wasPaused }
        }
    }

    /// Copies the sync does not touch.
    func remove(_ copies: [SyncCopy]) {
        makeRoom()
        if services.sync.remove(copies) { notice = .removing }
        refresh()
    }

    /// When it is, and why the sync leaves it alone.
    func note(_ copy: SyncCopy) -> String {
        let time = texts.moment(copy.start, isAllDay: copy.isAllDay, calendar: facts.calendar)
        if !copy.isRemovable { return time + ", " + Phrase.removeInCalendar(lang) }
        return switch copy.reason {
        case .changed: time + ", " + Phrase.changedByYou(lang)
        case .noOriginal: time + ", " + Phrase.noOriginal(lang)
        case nil: time
        }
    }

    func allowBlockedSync() {
        makeRoom()
        services.sync.allowBlocked()
    }

    /// The owner has seen what the first pass will do.
    var isSureOfTakeover: Bool { notice == .askTakeover && facts.dryRun != nil }

    /// Shows first what the first pass would do.
    func takeOverSync() {
        if isSureOfTakeover {
            services.sync.takeOverSync()
            notice = nil
            // From now on there are blocks at work, and they keep their name.
            if services.sync.syncTakeover == nil {
                change {
                    $0.blockTitle = $0.blockName
                    $0.keepsBlockTitle = true
                }
            }
        } else {
            services.sync.syncNow(dryRun: true)
            notice = .askTakeover
        }
    }

    func connectClaude(_ isOn: Bool) {
        do {
            let backup = isOn ? try services.claude.connect() : try services.claude.disconnect()
            notice = .hooks(backup: backup.map { ($0.path as NSString).abbreviatingWithTildeInPath })
        } catch {
            notice = .failed(explain(error))
        }
    }

    private func explain(_ error: any Error) -> String {
        switch error as? HooksInstaller.Problem {
        case .unreadable: Phrase.hooksUnreadable(lang)
        case .changedMeanwhile: Phrase.hooksChanged(lang)
        case .system(let message): message
        case nil: error.localizedDescription
        }
    }

    private func synced(_ report: SyncReport) -> String {
        report.isEmpty ? Phrase.calendarsInSync(lang) : texts.synced(added: report.added, changed: report.changed, removed: report.removed)
    }

    /// Why there is no answer. Nil while it is on its way.
    private var whyNoSync: String? {
        switch facts.syncState {
        case .noAccess: Phrase.noCalendarAccess(lang)
        case .notConfigured: Phrase.chooseBothCalendars(lang)
        default: facts.syncProblem
        }
    }

    /// What the page of the sync says when nothing has been pressed.
    var syncNoticeText: String? { notice == nil ? facts.syncProblem : noticeText }

    /// Nil when there is nothing to say on this page.
    var noticeText: String? {
        switch notice {
        case nil: nil
        case .dryRun, .askTakeover:
            facts.dryRun.map { texts.dryRun(added: $0.added, changed: $0.changed, removed: $0.removed) } ?? whyNoSync
        case .askRecorderTakeover: facts.takeoverPlan.map { texts.takeover(keepAudioDays: $0.keepAudioDays, losing: $0.losingSound) }
        case .synced: facts.syncState == .idle ? facts.lastSync.map(synced) : whyNoSync
        case .removing: facts.syncProblem
        case .removed: facts.removal.map { texts.removed($0.removed, refused: $0.refused) }
        case .askRemoval: facts.mirrored.map { texts.removal(of: $0.count, others: facts.otherCount) } ?? whyNoSync
        case .hooks where facts.isDemo: Phrase.demoNothingWritten(lang)
        case .hooks(let backup): backup.map { Phrase.backupAt(lang) + " " + $0 }
        case .failed(let message): message
        }
    }
}
