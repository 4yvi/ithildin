import AppKit
import CalendarCore
import CountryCore
import HintCore
import IthildinKit
import LightCore
import SwiftUI
import SyncCore
import Testing
@testable import Ithildin
@testable import NotchCore

/// A thing on the page as VoiceOver finds it.
@MainActor
private struct Control {
    var element: AnyObject
    var role: String
    var label: String
    var value: Any?

    /// Lists open a menu when they are pressed, so they are moved like sliders.
    @discardableResult
    func use(as text: String = "") -> Bool {
        if let field = (element as? NSCell)?.controlView as? NSTextField {
            field.window?.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            field.currentEditor()?.insertText(text)
            return true
        }
        if role == "AXSlider" || role == "AXButton" && (value as? String)?.isEmpty == false {
            return element.accessibilityPerformIncrement?() ?? false
        }
        return element.accessibilityPerformPress?() ?? false
    }
}

/// The window of the settings without the screen. Everything in it is found and pressed the way VoiceOver does it.
@MainActor
private final class Bench {
    let model: SettingsModel, island: IslandModel, window: SettingsWindow
    let clock = PreviewClock()

    init(
        _ section: SettingsSection, tab: EffectTab = .all, settings: NotchCore.Settings = DemoWorld.settings, services: Services? = nil, isStill: Bool = false
    ) {
        _ = NSApplication.shared
        // What VoiceOver does first of all. Without it the views say nothing.
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        island = IslandModel(services: services ?? DemoWorld(DemoWorld.Scene()).services, settings: settings)
        model = SettingsModel(island: island)
        island.onChange = { [weak model] in model?.refresh() }
        model.open(section)
        model.tab = tab
        model.askForFolder = { $0("/tmp/records") }
        window = SettingsWindow(size: CGSize(width: 840, height: 1300))
        window.contentView = NSHostingView(
            rootView: SettingsView(model: model).environment(\.previewClock, clock).environment(window.keyboard)
                .environment(\.forcedStillness, isStill)
        )
        settle()
    }

    func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<2 { RunLoop.main.run(mode: .default, before: Date()) }
    }

    var controls: [Control] {
        var found: [Control] = []
        func walk(_ element: AnyObject) {
            let role = (element.accessibilityRole?() ?? nil)?.rawValue ?? ""
            if role == "AXScrollBar" { return }
            let label = (element.accessibilityLabel?() ?? nil) ?? ""
            found.append(Control(element: element, role: role, label: label, value: element.accessibilityValue?() ?? nil))
            for child in (element.accessibilityChildren?() ?? nil) ?? [] { walk(child as AnyObject) }
        }
        if let view = window.contentView { walk(view) }
        return found
    }

    /// Those of the page itself, without the buttons of the window and the sections.
    var pageControls: [Control] {
        let roles: Set = ["AXButton", "AXCheckBox", "AXSlider", "AXTextField", "AXLink"], all = controls
        let start = all.firstIndex { $0.role == "AXScrollArea" } ?? all.endIndex
        return all[start...].filter { roles.contains($0.role) }
    }

    func press(_ label: String) throws {
        try #require(controls.last { $0.label == label }, "\(label)").use()
        settle()
    }
}

private func keys(_ settings: NotchCore.Settings) throws -> [String: NSObject] {
    try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: NSObject])
}

/// The list of the architecture: whatever is kept can be changed in the window, and every control does something.
@MainActor
@Test func everyKeyIsChangedByTheWindow() throws {
    var changed: Set<String> = []
    let tabs: [EffectTab] = [.all, .state(.work), .state(.rec), .state(.done)]
    let pages = SettingsSection.allCases.filter { $0 != .effects }.map { ($0, EffectTab.all, DemoWorld.settings) }
        + tabs.map { (.effects, $0, DemoWorld.settings) }
    for (section, tab, settings) in pages {
        let bench = Bench(section, tab: tab, settings: settings), start = bench.island.settings, before = try keys(start)
        var controls = bench.pageControls
        let count = controls.count
        #expect(count > 2)
        // The cards are many and alike, a few of them are enough. Those of the effects come after the list.
        let list = EffectTab.allCases.count, few = section == .effects ? list..<list + 3 : section == .country ? 0..<6 : section == .sounds ? 7..<16 : 0..<count
        for index in 0..<count where few.contains(index) || section == .effects && index >= count - 6 && tab == .all {
            bench.island.settings = start
            bench.model.refresh()
            bench.settle()
            guard controls.indices.contains(index) else { continue }
            let control = controls[index]
            #expect(!control.label.isEmpty, "\(section) \(index)")
            if control.label == Phrase.restoreDefaultSettings(.en) || !control.use(as: "gift") { continue }
            bench.settle()
            let after = try keys(bench.island.settings), different = Set(after.keys.filter { after[$0] != before[$0] })
            // The language also translates the title of the blocks.
            #expect(different.count <= (control.label == "Русский" ? 2 : 1), "\(control.label): \(different)")
            changed.formUnion(different)
            // Not a setting: a button may have made another page of this one.
            if different.isEmpty {
                bench.model.tab = tab
                bench.settle()
                controls = bench.pageControls
            }
        }
    }
    // This one is set by the takeover of the sync.
    let all = Set(NotchCore.Settings.CodingKeys.allCases.map(\.rawValue)).subtracting(["blockset"])
    #expect(changed == all, "nothing changes \(all.subtracting(changed).sorted())")
}

/// What is not in this build cannot be chosen, and the comparison is read out with its numbers.
@MainActor
@Test func aSpeechModelIsChosen() throws {
    let bench = Bench(.recorder), language = Phrase.speechLanguage(.en)
    func card(_ name: String) throws -> Control { try #require(bench.controls.first { $0.role == "AXButton" && $0.label.hasPrefix(name) }) }
    #expect(try card("Whisper").label == "Whisper, default, 574 MB" && card("GigaAM").label == "GigaAM, for Russian, 254 MB")
    #expect(bench.controls.contains { $0.label == language })
    #expect(bench.controls.contains { control in
        [control.label, control.value as? String].contains("TinyASR, fair. Disagrees with the majority: 10.8%. Time for 50 min of sound: 34 s. Only for comparison, cannot be chosen")
    })
    try bench.press("Apple, part of macOS")
    #expect(bench.island.settings.speechModel == .apple && bench.controls.contains { $0.label == language })
    try bench.press(card("GigaAM").label)
    #expect(bench.island.settings.speechModel == .giga)

    var scene = DemoWorld.Scene()
    scene.gigaFiles = .failed(nil)
    let failed = Bench(.recorder, settings: bench.island.settings, services: DemoWorld(scene).services)
    #expect(failed.controls.contains { $0.label == "GigaAM, for Russian, 254 MB, not downloaded" })
    #expect(failed.controls.contains { $0.role == "AXButton" && $0.label == "Try again, GigaAM" })
    let without = Bench(.recorder, services: NoServices.make())
    let sleeping = without.controls.first { $0.label == "GigaAM, for Russian, 254 MB, not in this build" }
    #expect(sleeping?.element.isAccessibilityEnabled?() == false)
}

@MainActor
@Test func theWindowSpeaksBothLanguages() throws {
    let bench = Bench(.general)
    try bench.press("Русский")
    #expect(bench.island.settings.language == .ru && bench.island.settings.blockTitle == "Занято")
    for section in SettingsSection.allCases {
        bench.model.open(section)
        bench.settle()
        #expect(bench.controls.contains { $0.role == "AXHeading" && $0.label == section.title(.ru) })
        // Only names stay in Latin letters.
        let names = ["Claude Code", "English", "1", "1.5", "2"]
        for control in bench.pageControls where !names.contains(control.label) {
            #expect(control.label.contains { ("а"..."я").contains($0.lowercased()) }, "\(control.label)")
        }
    }
    bench.model.open(.general)
    bench.settle()
    try bench.press(Phrase.restoreDefaultSettings(.ru))
    #expect(bench.island.settings.language == .en && bench.island.settings.personalCalendarID == DemoWorld.settings.personalCalendarID)
}

/// Parts without a service say so and have no live buttons.
@MainActor
@Test func buttonsWithoutServicesSleep() throws {
    let buttons: [(SettingsSection, [Phrase])] = [
        (.recorder, [.startRecording]), (.sync, [.syncNow, .dryRun, .removeMirrored]), (.claude, [.connect])
    ]
    for (section, names) in buttons {
        let sleeping = Bench(section, services: NoServices.make()), working = Bench(section, services: section == .claude ? unconnected : nil)
        #expect(sleeping.controls.contains { ($0.value as? String) == Phrase.partNotReady(.en) }, "\(section)")
        for name in names {
            func isEnabled(_ bench: Bench) throws -> Bool? {
                try #require(bench.controls.first { $0.label == name(.en) }, "\(name)").element.isAccessibilityEnabled?()
            }
            #expect(try isEnabled(sleeping) == false && isEnabled(working) == true, "\(name)")
        }
    }
    // Permissions nobody can ask for have no buttons at all.
    let general = Bench(.general, services: NoServices.make())
    #expect(!general.controls.contains { $0.label.hasPrefix(Phrase.allowAccess(.en)) })
}

@MainActor private var unconnected: Services {
    var scene = DemoWorld.Scene()
    scene.hasHooks = false
    return DemoWorld(scene).services
}

/// An account that is away for a while has not been taken out of the choice.
@MainActor
@Test func aMissingCalendarIsNotForgotten() {
    var settings = DemoWorld.settings
    settings.workCalendarID = "gone"
    let bench = Bench(.sync, settings: settings)
    func value(_ name: Phrase) -> String? { bench.controls.first { $0.label == name(.en) && $0.role == "AXButton" }?.value as? String }
    #expect(value(.workCalendar) == Phrase.calendarUnavailable(.en) && value(.personalCalendar) == "Personal")
    #expect(bench.island.settings.workCalendarID == "gone")
}

@Test func theWindowComesBackToAScreen() {
    let main = CGRect(x: 0, y: 0, width: 1440, height: 870), second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    func place(_ x: Double, _ y: Double, _ areas: [CGRect]) -> CGRect {
        GlassWindow.reachable(CGRect(x: x, y: y, width: 840, height: 590), on: areas)
    }
    #expect(place(2000, 300, [main, second]).minX == 2000)
    // The second screen is gone.
    #expect(main.contains(place(2000, 300, [main])))
    // Half of it is out, but it can be taken by its upper edge.
    #expect(place(1200, 100, [main]).minX == 1200 && place(100, -300, [main]).minY == -300)
    #expect(main.contains(place(100, 860, [main])) && main.contains(place(1400, 100, [main])))
    let small = CGRect(x: 0, y: 0, width: 800, height: 500)
    #expect(place(5000, 0, [small]) == small)
    #expect(place(5000, 0, []).minX == 5000)
}

@MainActor
@Test func claudeIsConnectedAndDisconnected() throws {
    let bench = Bench(.claude)
    try bench.press(Phrase.disconnect(.en))
    #expect(bench.model.facts.hooks == .notInstalled && bench.model.noticeText == Phrase.demoNothingWritten(.en))
    try bench.press(Phrase.connect(.en))
    #expect(bench.model.facts.hooks == .installed)
}

/// Removing asks first, and any other click takes the question away.
@MainActor
@Test func removingAsksFirst() throws {
    let bench = Bench(.sync)
    try bench.press(Phrase.removeMirrored(.en))
    #expect(bench.model.notice == .askRemoval)
    try bench.press(Phrase.pause(.en))
    #expect(bench.model.notice == nil)
    try bench.press(Phrase.removeMirrored(.en))
    try bench.press(Phrase.confirmRemove(.en))
    #expect(bench.model.notice == .removed && bench.model.facts.removal == Removal(removed: 14))
}

/// A sync that waits for the owner, next to a FlagSentry.
@MainActor
private final class Waiting: SyncProviding {
    var onChange: () -> Void = {}
    var state = SyncState.blocked(SyncReport(added: 30, removed: 2))
    var lastReport, dryRunReport: SyncReport?
    var mirrored: [SyncCopy]?
    var leftCopies: [SyncCopy] = []
    let otherCount = 0
    var problem: String?
    let personalName = "", workName = ""
    var syncTakeover: Takeover?
    var pressed: [String] = []
    func syncNow(dryRun: Bool) { pressed.append(dryRun ? "dry run" : "sync") }
    func findMirrored() {}
    let removal: Removal? = nil
    func remove(_ copies: [SyncCopy]) -> Bool {
        pressed.append("remove " + copies.map(\.id).joined(separator: " "))
        return true
    }
    func allowBlocked() { pressed.append("allow") }
    func takeOverSync() { pressed.append("take over") }
}

@MainActor
private final class Neighbour: CountryProviding {
    var onChange: () -> Void = {}
    let state = CountryState.unknown
    let otherProgram: String? = "FlagSentry"
}

@MainActor
@Test func aLargePassWaitsForAClick() throws {
    let waiting = Waiting()
    var services = DemoWorld(DemoWorld.Scene()).services
    (services.sync, services.country) = (waiting, Neighbour())
    let bench = Bench(.sync, services: services)
    func says(_ text: String) -> Bool { bench.controls.contains { ($0.value as? String)?.contains(text) == true || $0.label.contains(text) } }
    #expect(says("The sync wants to add 30, remove 2"))
    try bench.press(Phrase.allowOnce(.en))
    #expect(waiting.pressed == ["allow"])
    let start = DemoWorld(DemoWorld.Scene()).now
    waiting.leftCopies = ["Dinner", "Call", "Team"].compactMap { name in
        let mark = "[calmirror:c2p:0123456789abcdef]", isTeam = name == "Team"
        let event = CalendarEvent(id: name, key: name, title: name, start: start, end: start, notes: mark, attendees: isTeam ? 4 : nil)
        return SyncCopy(event: event, in: "p", reason: name == "Call" ? .noOriginal : .changed)
    }
    waiting.onChange()
    bench.settle()
    // By their names, and what cannot be removed has no button.
    #expect(says("3 copies the sync does not touch") && says("Dinner") && says(Phrase.changedByYou(.en)) && says(Phrase.noOriginal(.en)))
    #expect(says(Phrase.removeInCalendar(.en)) && !bench.controls.contains { $0.label == Phrase.removeOne(.en) + ", Team" })
    try bench.press(Phrase.removeOne(.en) + ", Call")
    try bench.press(Phrase.removeLeft(.en))
    #expect(waiting.pressed == ["allow", "remove Call", "remove Dinner Call Team"])

    // The part is off: the buttons that write are, too.
    bench.island.settings.enabledParts.remove(.mirror)
    bench.model.refresh()
    bench.settle()
    let writing = [Phrase.allowOnce, .removeLeft, .syncNow, .removeMirrored].map { $0(.en) }
    for label in writing {
        #expect(try #require(bench.controls.first { $0.label == label }, "\(label)").element.isAccessibilityEnabled?() == false, "\(label)")
    }
    bench.island.settings.enabledParts.insert(.mirror)
    waiting.leftCopies = []
    waiting.state = .blocked(SyncReport(), because: .marksLost(2))
    waiting.onChange()
    bench.settle()
    #expect(says(Formatters(.en).marksLost(2)))
    try bench.press(Phrase.leaveThem(.en))
    #expect(waiting.pressed.last == "allow")
    waiting.pressed = ["allow"]

    // The part is new here. The second click counts only when the dry run is there.
    waiting.state = .standby(reason: "")
    waiting.syncTakeover = Takeover(app: "CalMirror", isRunning: false, isReplacement: false)
    waiting.onChange()
    bench.settle()
    #expect(says(Phrase.syncIsOff(.en)) && !says("CalMirror"))
    try bench.press(Phrase.turnOn(.en))
    try bench.press(Phrase.turnOn(.en))
    waiting.dryRunReport = SyncReport(added: 1)
    waiting.onChange()
    bench.settle()
    #expect(says("Dry run: 1 to add"))
    try bench.press(Phrase.turnOnConfirm(.en))
    #expect(waiting.pressed == ["allow", "dry run", "dry run", "take over"])

    bench.model.open(.country)
    bench.settle()
    #expect(says("FlagSentry is running"))
}

@MainActor
@Test func previewsMoveOnlyWhileTheyAreSeen() {
    let bench = Bench(.effects, isStill: false)
    #expect(!bench.clock.isRunning)
    bench.clock.isAwake = true
    #expect(bench.clock.isRunning)
    // As long as it takes on a busy Mac.
    for _ in 0..<50 where bench.clock.ticks <= 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    #expect(bench.clock.ticks > 2)
    bench.model.open(.general)
    bench.settle()
    #expect(!bench.clock.isRunning)
    bench.model.open(.notch)
    bench.settle()
    #expect(bench.clock.isRunning)
    bench.clock.isAwake = false
    #expect(!bench.clock.isRunning)
}

/// For those who want less motion the clock never starts.
@MainActor
@Test func previewsMayStandStill() {
    let bench = Bench(.effects, isStill: true)
    bench.clock.isAwake = true
    for section in [SettingsSection.effects, .notch, .effects] {
        bench.model.open(section)
        bench.settle()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(!bench.clock.isRunning && bench.clock.ticks == 0)
    }
}

/// Nothing is cut: titles in places of a fixed width are narrower than their places, in the smallest window too.
@Test(arguments: [Lang.en, .ru])
func titlesFit(lang: Lang) {
    func width(_ text: String) -> Double { (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width }
    for section in SettingsSection.allCases { #expect(width(section.title(lang)) <= 180, "\(section.title(lang))") }
    let card = ((854.0 - 336 - 18) / 3).rounded(.down)
    let titles = BurstEffect.allCases.map { $0.title(lang) } + WorkEffect.allCases.map { $0.title(lang) }
        + HoverEffect.allCases.map { $0.title(lang) } + CalendarStyle.allCases.map { $0.title(lang) }
        + [Phrase.sameAsAll, .noFlash, .lightBlink, .asDesigned].map { $0(lang) }
    for title in titles { #expect(width(title) <= card - 26, "\(title)") }
    // The list over the effects, with an icon before every title.
    let column = (854.0 - 336 - 2 * EffectTab.margin - 2 * EffectTab.gap) / 3, room = column - 3 * EffectTab.padding - EffectTab.icon
    for tab in EffectTab.allCases { #expect(width(tab.title(lang)) <= room, "\(tab.title(lang))") }
    // Names of countries take as many lines as they need, only a single word has to fit into the usual window.
    for word in CountryList.inOrder(lang).find("").flatMap({ $0.name.split { " -".contains($0) } }) {
        #expect(width(String(word)) <= 183.3 - 66, "\(word)")
    }
}

/// Every state is on the page. What is chosen for one stays with it, and it goes back alone.
@MainActor
@Test func everyStateHasALightOfItsOwn() throws {
    #expect(Set(EffectTab.columns.joined().flatMap(EffectTab.states)) == Set(StateID.allCases).subtracting([.idle, .hear]))
    let bench = Bench(.effects)
    for tab in EffectTab.allCases { #expect(bench.pageControls.contains { $0.label == tab.name(.en) }, "\(tab)") }
    try bench.press(EffectTab.state(.rec).name(.en))
    #expect(bench.controls.contains { $0.role == "AXHeading" && $0.label == Phrase.whileItLasts(.en) })
    try bench.press(Phrase.workCrabs(.en))
    #expect(bench.island.settings.effects[.rec].light == .work(.crabs) && bench.model.isChanged(.state(.rec)))
    #expect(bench.pageControls.contains { $0.label == EffectTab.state(.rec).name(.en) && $0.value as? String == Phrase.effectChanged(.en) })
    // News do not last: only a flash to choose.
    try bench.press(EffectTab.state(.flag).name(.en))
    #expect(!bench.controls.contains { $0.label == Phrase.whileItLasts(.en) })
    try bench.press(Phrase.noFlash(.en))
    #expect(bench.island.settings.burst(of: .flag) == nil && bench.island.settings.burst(of: .ask) == .rays)
    try bench.press(Phrase.restoreSounds(.en) + ": " + EffectTab.state(.flag).name(.en))
    #expect(bench.island.settings.effects[.flag] == .init() && bench.model.isChanged(.state(.rec)))
}

/// A light and a flash have a colour each: one of the usual ones, or any other by its number.
@MainActor
@Test func aColourIsChosenOrTyped() throws {
    let bench = Bench(.effects, tab: .state(.rec))
    var chosen: EffectSettings.Choice { bench.island.settings.effects[.rec] }
    func says(_ phrase: Phrase) -> Bool { bench.controls.contains { ($0.value as? String) == phrase(.en) || $0.label == phrase(.en) } }
    /// Into the field of the light, which is the first one.
    func type(_ text: String) throws {
        try #require(bench.controls.first { $0.label == Phrase.colorByHex(.en) }).use(as: text)
        bench.settle()
        bench.window.makeFirstResponder(nil)
        bench.settle()
    }
    // The last one of this name belongs to the flash.
    try bench.press(Phrase.colorViolet(.en))
    #expect(chosen == .init(burstColor: Palette.violet))
    try type(" 75f ")
    #expect(chosen == .init(burstColor: Palette.violet, lightColor: RGBA(hex: 0x7755ff)))
    #expect(bench.model.lightColors(of: .rec) == [RGBA(hex: 0x7755ff)] && bench.model.burstColors(of: .rec) == [Palette.violet])
    #expect(bench.controls.contains { $0.label == Phrase.colorByHex(.en) && $0.value as? String == "#7755FF" })
    try type("moon")
    #expect(says(.wrongHex) && chosen.lightColor == RGBA(hex: 0x7755ff))
    try type("#101040")
    #expect(!says(.wrongHex) && says(.darkColor) && chosen.lightColor == RGBA(hex: 0x101040))
    try bench.press(Phrase.restoreSounds(.en) + ": " + EffectTab.state(.rec).name(.en))
    #expect(chosen == .init() && !says(.darkColor) && !bench.model.isChanged(.state(.rec)))
}

/// What is only being typed goes with "Put back as it was" and with Escape, and is not written later.
@MainActor
@Test func whatIsBeingTypedCanBeDropped() throws {
    let bench = Bench(.effects, tab: .state(.rec))
    var chosen: EffectSettings.Choice { bench.island.settings.effects[.rec] }
    func type(_ text: String) throws {
        try #require(bench.controls.first { $0.label == Phrase.colorByHex(.en) }).use(as: text)
        bench.settle()
        #expect(bench.controls.contains { $0.label == Phrase.colorByHex(.en) && $0.value as? String == text })
    }
    func leave() {
        bench.window.makeFirstResponder(nil)
        bench.settle()
    }
    // The light has no colour of its own before and after.
    try bench.press(Phrase.colorViolet(.en))
    try type("#123456")
    try bench.press(Phrase.restoreSounds(.en) + ": " + EffectTab.state(.rec).name(.en))
    leave()
    #expect(chosen == .init())
    try type("#123456")
    let editor = try #require(bench.window.firstResponder as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.cancelOperation))
    bench.settle()
    leave()
    #expect(chosen == .init() && !bench.controls.contains { $0.value as? String == "#123456" })
}

/// Without a flash its colour is only of use to news, for their outline. It is hidden elsewhere, not forgotten.
@MainActor
@Test func theColourOfNoFlashIsHidden() throws {
    var settings = DemoWorld.settings
    for state in [StateID.rec, .done] { settings.effects[state] = .init(burst: .off, burstColor: Palette.lime) }
    func rows(_ state: StateID) -> Int {
        Bench(.effects, tab: .state(state), settings: settings).controls.count { $0.label == Phrase.colorByHex(.en) }
    }
    #expect(rows(.rec) == 1 && rows(.done) == 1)
    let bench = Bench(.effects, tab: .state(.rec), settings: settings)
    try bench.press(Phrase.sameAsAll(.en))
    #expect(bench.controls.count { $0.label == Phrase.colorByHex(.en) } == 2)
    #expect(bench.island.settings.effects[.rec] == .init(burstColor: Palette.lime))
}

@MainActor
@Test func theFoldersOfTheHintsAreChosen() throws {
    let bench = Bench(.hints), all = Phrase.allProjects(.en) + ": "
    var hints: HintSettings { bench.island.settings.hints }
    let projects = bench.model.facts.hintProjects, wide = try #require(projects.first { $0.isTooWide }), usual = try #require(projects.first)
    // Too wide: only when the owner says so.
    try bench.press(all + bench.model.short(wide.path))
    #expect(hints.includedProjects == [wide.path])
    try bench.press(all + bench.model.short(usual.path))
    #expect(hints.excludedProjects == [usual.path] && !bench.model.isOn(usual))
    try bench.press(all + bench.model.short(usual.path))
    #expect(hints.excludedProjects.isEmpty)
    // Their light is chosen among the others, and putting it back leaves the colour alone.
    bench.model.setLightColor(Palette.violet, of: .hint)
    try bench.press(Phrase.openEffects(.en))
    try bench.press(Phrase.workCrabs(.en))
    #expect(bench.island.settings.effects[.hint] == .init(light: .work(.crabs), lightColor: Palette.violet))
    try bench.press(Phrase.restoreSounds(.en) + ": " + EffectTab.state(.hint).name(.en))
    #expect(bench.island.settings.effects[.hint] == .init(lightColor: Palette.violet))
}

/// Whatever would not work is not taken, and the page says why. While the keys are awaited, all the shortcuts wait.
@MainActor
@Test func aShortcutIsChosen() throws {
    let bench = Bench(.shortcuts), model = bench.model, new = HotKey(code: 38, mods: HotKey.control | HotKey.option)
    var pauses: [Bool] = []
    var shortcuts: ShortcutSettings { bench.island.settings.shortcuts }
    let ofSystem = HotKey(code: 49, mods: HotKey.control), taken = HotKey(code: 40, mods: HotKey.control)
    var looks = 0
    model.keys = ShortcutKeys(isFree: { $0 != taken }, ofSystem: { looks += 1; return [ofSystem] }, refused: { [.panel] }, pause: { pauses.append($0) })
    model.windowOpened()
    let title = ShortcutAction.record.title(.en), usual = ShortcutAction.record.usual
    let field = try #require(bench.controls.last { $0.label == Phrase.hotKey(.en) + ", " + title })
    #expect(field.element.accessibilityPerformPress?() == true)
    bench.settle()
    #expect(model.takenFor == .record && pauses == [true])
    for (key, problem) in [(ShortcutAction.hints.usual, .used(.hints)), (ofSystem, .ofSystem), (taken, .taken)] as [(HotKey?, ShortcutProblem)] {
        model.beginShortcut(.record)
        model.setShortcut(key, for: .record)
        bench.settle()
        #expect(model.shortcutProblem(.record) == problem && shortcuts[.record] == usual)
        #expect(bench.controls.contains { ($0.label + " " + ($0.value as? String ?? "")).contains(problem.text(.en)) }, "\(problem)")
    }
    model.setShortcut(new, for: .record)
    #expect(shortcuts[.record] == new && model.shortcutProblem(.record) == nil && model.shortcutProblem(.panel) == .taken)
    // Nobody presses the keys any more: the others must not wait for ever.
    model.beginShortcut(.pin)
    model.windowLeft()
    #expect(model.takenFor == nil && pauses.last == false)
    bench.settle()
    try bench.press(Phrase.remove(.en) + ", " + title)
    #expect(shortcuts[.record] == nil)
    try bench.press(Phrase.usualShortcuts(.en))
    // Those of macOS are read when the window comes back, not with every change.
    #expect(shortcuts == ShortcutSettings() && looks == 1)
}
