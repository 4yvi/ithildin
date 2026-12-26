import CalendarCore
import ClaudeCore
import IthildinKit
import LightCore
import NotchCore
import RecorderCore
import SwiftUI
import SyncCore

struct GeneralPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, facts = model.facts
        PageTitle(title: .general, note: .generalNote, lang: lang)
        if !facts.hasNotch { NoticeLine(text: Phrase.noNotch(lang)).padding(.top, -10).padding(.bottom, 14) }
        Rows {
            Row(Phrase.language(lang)) {
                Segments(name: Phrase.language(lang), choices: [(Lang.en, "English"), (.ru, "Русский")], selected: lang) { model.setLanguage($0) }
            }
            Row(Phrase.launchAtLogin(lang), note: loginNote?(lang)) {
                if facts.login == .needsApproval {
                    TextButton(Phrase.systemSettings(lang), name: Phrase.systemSettings(lang) + ", " + Phrase.launchAtLogin(lang)) {
                        model.openLoginSettings()
                    }
                }
                Switch(name: Phrase.launchAtLogin(lang), isOn: facts.login == .on) { model.setLaunchesAtLogin($0) }
                    .disabled(!facts.hasLogin || facts.login == .wrongFolder)
            }
        }
        NoticeLine(text: facts.loginProblem.map { Phrase.loginFailed(lang) + " " + $0 })
        Heading(Phrase.permissions(lang))
        Rows {
            Row(Phrase.calendars(lang), note: Phrase.calendarAccessNote(lang)) {
                access(facts.calendarAccess, isReady: facts.hasCalendar, name: Phrase.calendars(lang)) { model.allowCalendars() }
            }
            Row(Phrase.microphoneAndCallAudio(lang), note: Phrase.recorderAccessNote(lang)) {
                access(
                    facts.soundAccess, isReady: facts.hasRecorder, lacksOnlyCallAudio: facts.lacksOnlyCallAudio,
                    name: Phrase.microphoneAndCallAudio(lang)
                ) { model.allowSound() }
            }
        }
        Heading(Phrase.reset(lang))
        Rows {
            Row(Phrase.restoreDefaultSettings(lang), note: Phrase.resetNote(lang)) {
                TextButton(Phrase.resetButton(lang), name: Phrase.restoreDefaultSettings(lang)) { model.reset() }
            }
        }
    }

    private var loginNote: Phrase? {
        if !model.facts.hasLogin { return .loginNotReady }
        return switch model.facts.login {
        case .on, .off: nil
        case .needsApproval: .loginNeedsApproval
        case .wrongFolder: .loginWrongFolder
        }
    }

    /// What the system says, and a button when there is something to do about it. Without a service nobody needs the access
    /// yet, so nobody asks for it.
    @ViewBuilder private func access(
        _ access: AccessState, isReady: Bool, lacksOnlyCallAudio: Bool = false, name: String, ask: @escaping () -> Void
    ) -> some View {
        let lang = model.lang
        if !isReady && access == .unknown && !lacksOnlyCallAudio {
            word(.notYet)
        } else {
            switch access {
            case .granted: word(.allowed)
            case .denied: word(.notAllowed)
            case .unknown: word(lacksOnlyCallAudio ? .microphoneOnly : .notAsked)
            }
            if isReady && access != .granted {
                // The system asks only once, after that there is a switch.
                let title = (access == .denied ? Phrase.systemSettings : .allowAccess)(lang)
                TextButton(title, name: title + ", " + name, action: ask)
            }
        }
    }

    private func word(_ phrase: Phrase) -> some View { Line(phrase(model.lang)).fixedSize().foregroundStyle(Look.dim) }
}

struct NotchPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings
        PageTitle(title: .notch, note: .notchNote, lang: lang)
        Rows {
            Row(Phrase.openOn(lang), note: (settings.opensOn == .hover ? Phrase.openOnHoverNote : .openOnClickNote)(lang)) {
                Segments(
                    name: Phrase.openOn(lang), choices: [(OpenMode.hover, Phrase.hover(lang)), (.click, Phrase.click(lang))],
                    selected: settings.opensOn
                ) { model.setOpening($0) }
            }
        }
        Heading(Phrase.hoverHint(lang))
        Cards {
            ForEach(Array(HoverEffect.allCases.enumerated()), id: \.element) { index, effect in
                PictureCard(title: effect.title(lang), isOn: settings.hover == effect) { model.select(effect) } picture: {
                    EffectPreview(subject: .hover(effect), index: index)
                }
            }
        }
        Heading(Phrase.outline(lang))
        Rows {
            Row(Phrase.thickness(lang)) {
                Segments(
                    name: Phrase.thickness(lang), choices: Settings.thicknesses.map { ($0, $0.formatted(.number.locale(.init(identifier: "en_US")))) },
                    selected: settings.thickness
                ) { value in model.changeLight { $0.thickness = value } }
            }
            Row(Phrase.glow(lang)) {
                Ruler(name: Phrase.glow(lang), value: settings.glow, range: Settings.glowRange) { value in
                    model.changeLight { $0.glow = value }
                }
            }
            Row(Phrase.size(lang)) {
                Segments(name: Phrase.size(lang), choices: [(1.0, Phrase.actual(lang)), (1.4, Phrase.larger(lang))], selected: settings.zoom) { value in
                    model.change { $0.zoom = value }
                }
            }
        }
        Heading(Phrase.fullScreen(lang))
        Rows {
            SwitchRow(Phrase.hideInFullScreen(lang), note: Phrase.fullScreenNote(lang), isOn: settings.hidesInFullScreen) { isOn in
                model.change { $0.hidesInFullScreen = isOn }
            }
        }
    }
}

struct EffectsPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, isWork = model.tab == .work
        PageTitle(title: .effects, note: .burstEffectNote, lang: lang)
        Flow {
            ForEach(EffectTab.allCases, id: \.self) { tab in
                Chip(icon: tab.icon, title: tab.title(lang), isOn: tab == model.tab) { model.select(tab) }
            }
        }
        .padding(.bottom, 12)
        // As high as the longest one, so that the pictures stay where they are.
        ZStack(alignment: .topLeading) {
            ForEach(EffectTab.allCases, id: \.self) { tab in
                let isShown = tab == model.tab
                Line(PageTitle.lines(tab.note(lang)), limit: nil).fixedSize().opacity(isShown ? 1 : 0)
                    .accessibilityLabel(tab.note(lang)).accessibilityHidden(!isShown)
            }
        }
        .foregroundStyle(Look.dim)
        .padding(.bottom, 14)
        Cards { if isWork { work } else { bursts } }.id(model.tab)
        Rows {
            if isWork {
                Row(Phrase.reach(lang)) {
                    Segments(
                        name: Phrase.reach(lang),
                        choices: [(Reach.notch, Phrase.reachContour(lang)), (.near, Phrase.reachNearby(lang)), (.edge, Phrase.reachEdge(lang))],
                        selected: model.settings.reach
                    ) { value in model.changeLight { $0.reach = value } }
                }
            } else {
                SwitchRow(Phrase.differentEveryTime(lang), note: Phrase.randomEffectNote(lang), isOn: model.settings.picksRandomBurst) { isOn in
                    model.change { $0.picksRandomBurst = isOn }
                }
                SwitchRow(Phrase.shade(lang), note: Phrase.shadeNote(lang), isOn: model.settings.hasShade) { isOn in
                    model.change { $0.hasShade = isOn }
                }
            }
            Row(Phrase.speed(lang)) {
                Ruler(name: Phrase.speed(lang), value: model.settings.speed, range: Settings.speedRange) { value in
                    model.changeLight { $0.speed = value }
                }
            }
        }
        .padding(.top, 14)
    }

    @ViewBuilder private var bursts: some View {
        let isAll = model.tab == .all, lang = model.lang
        if !isAll {
            PictureCard(title: Phrase.sameAsAll(lang), isOn: model.burst == nil) { model.select(BurstEffect?.none) } picture: {
                EffectPreview(subject: .burst(model.settings.burst), index: 0, colors: model.partColors)
            }
        }
        ForEach(Array(BurstEffect.allCases.enumerated()), id: \.element) { index, effect in
            PictureCard(title: effect.title(lang), isOn: model.burst == effect) { model.select(effect) } picture: {
                EffectPreview(subject: .burst(effect), index: index + (isAll ? 0 : 1), colors: model.partColors)
            }
        }
    }

    private var work: some View {
        ForEach(Array(WorkEffect.allCases.enumerated()), id: \.element) { index, effect in
            PictureCard(title: effect.title(model.lang), isOn: model.settings.work == effect) { model.select(effect) } picture: {
                EffectPreview(subject: .work(effect), index: index, colors: model.partColors)
            }
        }
    }
}

struct CalendarPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings
        PageTitle(title: .calendar, note: .calendarNote, lang: lang)
        Cards {
            ForEach(CalendarStyle.allCases, id: \.self) { style in
                PictureCard(title: style.title(lang), isOn: settings.calendarStyle == style) { model.select(style) } picture: {
                    Thumbnail(style: style)
                }
            }
        }
        .padding(.bottom, 14)
        Rows {
            SwitchRow(Phrase.showMeetingsInTheNotch(lang), isOn: settings.enabledParts.contains(.cal)) { model.set(.cal, isOn: $0) }
            SwitchRow(Phrase.workCalendar(lang), isOn: settings.showsWork) { isOn in model.change { $0.showsWork = isOn } }
            SwitchRow(Phrase.personalCalendar(lang), isOn: settings.showsPersonal) { isOn in model.change { $0.showsPersonal = isOn } }
            Row(Phrase.remindBefore(lang)) {
                Segments(
                    name: Phrase.remindBefore(lang), choices: Settings.warnings.map { ($0, model.texts.minutes($0)) },
                    selected: settings.warnMinutes
                ) { value in model.change { $0.warnMinutes = value } }
            }
            SwitchRow(Phrase.keepLastMinute(lang), note: Phrase.lastMinuteNote(lang), isOn: settings.keepsLastMinuteLit) { isOn in
                model.change { $0.keepsLastMinuteLit = isOn }
            }
        }
        if !model.facts.hasCalendar { NoticeLine(text: Phrase.partNotReady(lang)) }
    }
}

private struct Thumbnail: View {
    var style: CalendarStyle

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Thumbnails.width, size.height / Thumbnails.height)
            let left = (size.width - Thumbnails.width * scale) / 2, top = (size.height - Thumbnails.height * scale) / 2
            // Edges on whole pixels, as browsers draw crisp ones.
            func snap(_ value: Double) -> Double { (value * 2).rounded() / 2 }
            for block in Thumbnails.blocks(style) {
                let x = snap(left + block.x * scale), y = snap(top + block.y * scale)
                let right = snap(left + (block.x + block.width) * scale), bottom = snap(top + (block.y + block.height) * scale)
                context.fill(Path(CGRect(x: x, y: y, width: right - x, height: bottom - y)), with: .color(Color(block.color)))
            }
        }
    }
}

struct RecorderPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings, facts = model.facts
        PageTitle(title: .meetingRecorder, note: .recorderNote, lang: lang)
        if let takeover = facts.recorderTakeover {
            VStack(alignment: .leading, spacing: 0) {
                TakeoverRow(takeover: takeover, lang: lang, isSure: model.isSureOfRecorderTakeover) { model.takeOverRecording() }
                if model.notice == .askRecorderTakeover { NoticeLine(text: model.noticeText) }
            }
            .padding(.bottom, 14)
        }
        Rows {
            SwitchRow(Phrase.meetingRecorder(lang), isOn: settings.enabledParts.contains(.meet)) { model.set(.meet, isOn: $0) }
            SwitchRow(Phrase.offerToRecord(lang), note: Phrase.offerNote(lang), isOn: settings.offersToRecord) { isOn in
                model.change { $0.offersToRecord = isOn }
            }
            SwitchRow(Phrase.askWhenCallEnds(lang), note: Phrase.askStopNote(lang), isOn: settings.asksWhenCallEnds) { isOn in
                model.change { $0.asksWhenCallEnds = isOn }
            }
            SwitchRow(Phrase.writeSummary(lang), isOn: settings.writesSummary) { isOn in model.change { $0.writesSummary = isOn } }
            Row(Phrase.keepAudio(lang), note: Phrase.keepAudioNote(lang)) {
                PopUpList(
                    name: Phrase.keepAudio(lang), choices: Settings.audioDays.map { ($0, $0 == 0 ? Phrase.always(lang) : model.texts.days($0)) },
                    selected: settings.keepAudioDays
                ) { value in model.change { $0.keepAudioDays = value } }
            }
            Row(Phrase.recordingsFolder(lang), note: model.folderTitle) {
                TextButton(Phrase.open(lang), name: Phrase.open(lang) + ", " + Phrase.recordingsFolder(lang)) { model.openFolder() }
                    .disabled(!facts.hasRecorder)
                TextButton(Phrase.choose(lang), name: Phrase.choose(lang) + ", " + Phrase.recordingsFolder(lang)) { model.chooseFolder() }
            }
        }
        Heading(Phrase.recentMeetings(lang))
        if facts.recent.isEmpty {
            Rows { Row(Phrase.recentEmpty(lang)) { EmptyView() } }
        } else {
            Rows { ForEach(facts.recent) { recording($0) } }
        }
        Flow {
            TextButton((facts.isBusyRecording ? Phrase.stopRecording : .startRecording)(lang)) {
                if facts.isBusyRecording { model.stopRecording() } else { model.startRecording() }
            }
            .disabled(!facts.hasRecorder || facts.recorderTakeover != nil)
        }
        .padding(.top, 14)
        NoticeLine(text: facts.hasRecorder ? (model.notice == .askRecorderTakeover ? nil : model.noticeText) ?? facts.recorderNote?(lang) : Phrase.partNotReady(lang))
    }

    private func recording(_ row: RecordingRow) -> some View {
        let lang = model.lang, title = row.title ?? Phrase.callWithoutAnEvent(lang)
        let time = model.texts.recorded(row.startedAt, minutes: row.minutes, now: model.facts.now, calendar: model.facts.calendar)
        return Row(title, note: failure(row).map { time + ". " + $0 } ?? time) {
            switch row.stage {
            case .ready where row.summaryProblem != nil:
                TextButton(Phrase.writeSummaryAgain(lang), name: Phrase.writeSummaryAgain(lang) + ", " + title) { model.transcribe(row.id) }
                LinkButton(title: Phrase.transcript(lang), name: Phrase.transcript(lang) + ", " + title) { model.openTranscript(row.id) }
            case .ready:
                LinkButton(title: Phrase.summary(lang), name: Phrase.summary(lang) + ", " + title) { model.openSummary(row.id) }
                LinkButton(title: Phrase.transcript(lang), name: Phrase.transcript(lang) + ", " + title) { model.openTranscript(row.id) }
            case .transcribing(let progress):
                Line(Phrase.transcribingNow(lang) + " \(Int((progress * 100).rounded()))%").fixedSize().foregroundStyle(Look.dim)
            case .waiting, .failed:
                TextButton(Phrase.transcribe(lang), name: Phrase.transcribe(lang) + ", " + title) { model.transcribe(row.id) }
            }
        }
    }

    private func failure(_ row: RecordingRow) -> String? { if case .failed(let message) = row.stage { message } else { row.summaryProblem } }
}

/// Another program still does the work of this part.
struct TakeoverRow: View {
    var takeover: Takeover
    var lang: Lang
    /// The owner has seen what will happen.
    var isSure: Bool
    var action: () -> Void

    var body: some View {
        let texts = Formatters(lang)
        Rows {
            if takeover.isReplacement {
                Row(texts.stillDoneBy(takeover.app), note: takeover.isRunning ? texts.quitFirst(takeover.app) : Phrase.takeOverReady(lang)) {
                    TextButton((isSure ? Phrase.takeOverConfirm : .takeOver)(lang), action: action).disabled(takeover.isRunning)
                }
            } else {
                Row(Phrase.syncIsOff(lang), note: Phrase.syncIsOffNote(lang)) {
                    TextButton((isSure ? Phrase.turnOnConfirm : .turnOn)(lang), action: action)
                }
            }
        }
    }
}

struct SyncPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings, facts = model.facts
        let isOn = settings.enabledParts.contains(.mirror), isAble = facts.hasSync && isOn && facts.syncTakeover == nil
        PageTitle(title: .calendarSync, note: .syncNote, lang: lang)
        if let takeover = facts.syncTakeover {
            VStack(alignment: .leading, spacing: 0) {
                TakeoverRow(takeover: takeover, lang: lang, isSure: model.isSureOfTakeover) { model.takeOverSync() }.disabled(!isOn)
                if model.notice == .askTakeover { NoticeLine(text: model.noticeText) }
            }
            .padding(.bottom, 14)
        }
        questions(isAble: isAble)
        Rows {
            SwitchRow(Phrase.keepCalendarsInSync(lang), isOn: settings.enabledParts.contains(.mirror)) { model.set(.mirror, isOn: $0) }
            SwitchRow(Phrase.pause(lang), isOn: settings.isSyncPaused) { isOn in model.change { $0.isSyncPaused = isOn } }
        }
        Heading(Phrase.calendars(lang))
        Rows {
            Row(Phrase.personalCalendar(lang)) {
                calendars(.personalCalendar, facts.personal, settings.personalCalendarID) { id in model.change { $0.personalCalendarID = id } }
            }
            Row(Phrase.workCalendar(lang)) {
                calendars(.workCalendar, facts.work, settings.workCalendarID) { id in model.change { $0.workCalendarID = id } }
            }
        }
        if facts.hasCalendar && facts.calendarAccess != .granted { NoticeLine(text: Phrase.noCalendarAccess(lang)) }
        Heading(Phrase.rules(lang))
        rules
        Flow {
            TextButton(Phrase.syncNow(lang)) { model.syncNow() }.disabled(!isAble)
            TextButton(Phrase.dryRun(lang)) { model.dryRun() }.disabled(!facts.hasSync)
            TextButton((model.notice == .askRemoval ? Phrase.confirmRemove : .removeMirrored)(lang)) { model.removeMirrored() }.disabled(!isAble)
        }
        .padding(.top, 14)
        NoticeLine(text: facts.hasSync ? model.notice == .askTakeover ? nil : model.syncNoticeText : Phrase.partNotReady(lang))
        if model.notice == .askRemoval, let mirrored = facts.mirrored, !mirrored.isEmpty { copies(mirrored) { _ in EmptyView() } }
    }

    /// What waits for a click.
    @ViewBuilder private func questions(isAble: Bool) -> some View {
        let lang = model.lang
        if case .blocked(let plan, let reason) = model.facts.syncState {
            let question = Self.question(reason)
            let title = if case .marksLost(let count) = reason {
                model.texts.marksLost(count)
            } else {
                model.texts.largePass(added: plan.added, changed: plan.changed, removed: plan.removed)
            }
            Rows {
                Row(title, note: question.note(lang)) {
                    TextButton(question.answer(lang)) { model.allowBlockedSync() }.disabled(!isAble)
                }
            }
            .padding(.bottom, 14)
        }
        let left = model.facts.leftCopies
        if !left.isEmpty {
            Rows {
                Row(model.texts.leftAlone(left.count), note: Phrase.leftAloneNote(lang)) {
                    TextButton(Phrase.removeLeft(lang)) { model.remove(left) }.disabled(!isAble || !left.contains(where: \.isRemovable))
                }
            }
            copies(left) { copy in
                if copy.isRemovable {
                    TextButton(Phrase.removeOne(lang), name: Phrase.removeOne(lang) + ", " + copy.title) { model.remove([copy]) }.disabled(!isAble)
                }
            }
            .padding(.bottom, 14)
        }
    }

    private static func question(_ reason: HoldReason) -> (note: Phrase, answer: Phrase) {
        switch reason {
        case .large: (.largePassNote, .allowOnce)
        case .sourcesGone: (.sourcesGoneNote, .allowOnce)
        case .copiesGone: (.copiesGoneNote, .allowOnce)
        case .marksLost: (.marksLostNote, .leaveThem)
        case .notShown: (.notShownNote, .allowOnce)
        }
    }

    /// Nothing is removed that has not been on the page by its name.
    private func copies(_ copies: [SyncCopy], @ViewBuilder control: @escaping (SyncCopy) -> some View) -> some View {
        let rows = Rows {
            ForEach(copies.indices, id: \.self) { index in
                Row(copies[index].title, note: model.note(copies[index])) { control(copies[index]) }
            }
        }
        // A long list does not push the rest of the page away. Half a row at its end shows that there is more.
        return Group { if copies.count > 5 { ScrollView { rows }.frame(height: 226) } else { rows } }.padding(.top, 8)
    }

    private var rules: some View {
        let lang = model.lang, settings = model.settings
        return Rows {
            SwitchRow(Phrase.personalToWork(lang), note: Phrase.personalToWorkNote(lang), isOn: settings.mirrorsPersonalToWork) { isOn in
                model.change { $0.mirrorsPersonalToWork = isOn }
            }
            SwitchRow(Phrase.workToPersonal(lang), note: Phrase.workToPersonalNote(lang), isOn: settings.mirrorsWorkToPersonal) { isOn in
                model.change { $0.mirrorsWorkToPersonal = isOn }
            }
            SwitchRow(Phrase.skipAllDay(lang), isOn: settings.skipsAllDay) { isOn in model.change { $0.skipsAllDay = isOn } }
            SwitchRow(Phrase.skipFree(lang), isOn: settings.skipsFree) { isOn in model.change { $0.skipsFree = isOn } }
            Row(Phrase.blockTitle(lang), note: Phrase.blockTitleNote(lang)) {
                Field(name: Phrase.blockTitle(lang), text: settings.blockTitle, prompt: Phrase.busy(lang), width: 220) { text in
                    model.change { $0.blockTitle = text }
                }
            }
            Row(Phrase.neverMirrorWords(lang), note: Phrase.separatedByCommas(lang)) {
                Field(name: Phrase.neverMirrorWords(lang), text: settings.excludedWords, prompt: Phrase.doctorGift(lang), width: 220) { text in
                    model.change { $0.excludedWords = text }
                }
            }
        }
    }

    private func calendars(_ name: Phrase, _ choices: [CalendarChoice], _ selected: String, _ set: @escaping (String) -> Void) -> some View {
        var all = [("", Phrase.notSelected(model.lang))] + choices.map { ($0.id, $0.title) }
        // It is still chosen, only not to be seen now: its account may be switched off for a while.
        if !all.contains(where: { $0.0 == selected }) { all.append((selected, Phrase.calendarUnavailable(model.lang))) }
        return PopUpList(name: name(model.lang), choices: all, selected: selected, set: set)
    }
}

struct CountryPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings, found = CountryList.inOrder(lang).find(model.search)
        PageTitle(title: .country, note: .countryNote, lang: lang)
        Rows {
            SwitchRow(Phrase.showCountry(lang), note: Phrase.showCountryNote(lang), isOn: settings.enabledParts.contains(.flag)) {
                model.set(.flag, isOn: $0)
            }
            SwitchRow(Phrase.tellMeWhenItChanges(lang), isOn: settings.tellsAboutCountry) { isOn in model.change { $0.tellsAboutCountry = isOn } }
            SwitchRow(Phrase.lightInTheColorsOfTheFlag(lang), isOn: settings.lightsInFlagColors) { isOn in
                model.change { $0.lightsInFlagColors = isOn }
            }
        }
        if let other = model.facts.otherCountryProgram { NoticeLine(text: model.texts.alsoShown(by: other)) }
        if !model.facts.hasCountry { NoticeLine(text: Phrase.partNotReady(lang)) }
        Heading(Phrase.allFlags(lang))
        Field(name: Phrase.searchCountries(lang), text: model.search, prompt: Phrase.searchCountries(lang)) { model.search = $0 }
            .padding(.bottom, 10)
        if found.isEmpty { Line(Phrase.noSuchCountry(lang)).foregroundStyle(Look.dim).padding(.top, 3) }
        Cards {
            ForEach(found) { country in
                FlagCard(country: country, isOn: country.id == model.country) { model.tryCountry(country.id) }
            }
        }
    }
}

private struct FlagCard: View {
    var country: CountryList.Country
    var isOn: Bool
    var action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Press(name: country.name, isSelected: isOn, radius: 14, action: action) {
            HStack(spacing: 10) {
                if let flag = FlagImages.image(country.id) {
                    Image(decorative: flag, scale: 2).interpolation(.none)
                }
                Line(country.name, lineHeight: 15.6, limit: nil).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxHeight: .infinity)
            .modifier(CardGround(isOn: isOn, isHovering: isHovering))
        }
        .onHover { isHovering = $0 }
    }
}

struct ClaudePage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings
        PageTitle(title: .claudeCode, note: .claudeNote, lang: lang)
        Rows {
            SwitchRow(Phrase.showClaudeCode(lang), isOn: settings.enabledParts.contains(.claude)) { model.set(.claude, isOn: $0) }
            SwitchRow(Phrase.openWhenAsked(lang), note: Phrase.askOpenNote(lang), isOn: settings.opensWhenAsked) { isOn in
                model.change { $0.opensWhenAsked = isOn }
            }
            SwitchRow(Phrase.stayQuiet(lang), note: Phrase.quietNote(lang), isOn: settings.quiet) { isOn in model.change { $0.quiet = isOn } }
            SwitchRow(Phrase.lightUpWhenDone(lang), isOn: settings.lightsUpWhenDone) { isOn in model.change { $0.lightsUpWhenDone = isOn } }
        }
        Heading(Phrase.connection(lang))
        connection
        NoticeLine(text: model.facts.hasClaude ? model.noticeText : Phrase.partNotReady(lang))
        Heading(Phrase.tryIt(lang))
        Flow {
            TextButton(Phrase.needsPermission(lang)) { model.tryOut(.ask) }
            TextButton(Phrase.tryAskWhileRecording(lang)) { model.tryOut(.askWhileRecording) }
            TextButton(Phrase.tryDone(lang)) { model.tryOut(.done) }
        }
        .padding(.top, 1)
    }

    private var connection: some View {
        let lang = model.lang, facts = model.facts
        let (title, note): (Phrase, Phrase) = switch facts.hooks {
        case .installed: (.hooksInstalled, .hooksInstalledNote)
        case .partial: (.hooksPartial, .hooksPartialNote)
        case .notInstalled: (.hooksMissing, .hooksNote)
        }
        return Rows {
            Row(title(lang), note: note(lang)) {
                HStack(spacing: 6) {
                    if facts.hooks != .installed { TextButton(Phrase.connect(lang)) { model.connectClaude(true) } }
                    if facts.hooks != .notInstalled { TextButton(Phrase.disconnect(lang)) { model.connectClaude(false) } }
                }
                .disabled(!facts.hasClaude)
            }
        }
    }
}
