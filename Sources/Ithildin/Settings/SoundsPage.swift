import IthildinKit
import NotchCore
import SoundCore
import SwiftUI

extension SoundID {
    private static let titles: [SoundID: Phrase] = [
        .ask: .tuneAsk, .rise: .tuneRise, .low: .tuneLow, .bell: .tuneBell, .echo: .tuneEcho, .chord: .tuneChord,
        .knock: .tuneKnock, .drop: .tuneDrop, .spark: .tuneSpark, .turn: .tuneTurn, .fall: .tuneFall, .cuckoo: .tuneCuckoo,
        .door: .tuneDoor, .run: .tuneRun, .sky: .tuneSky, .breath: .tuneBreath, .answer: .tuneAnswer, .step: .tuneStep,
        .third: .tuneThird, .dawn: .tuneDawn, .dusk: .tuneDusk, .wink: .tuneWink, .clock: .tuneClock, .finale: .tuneFinale
    ]

    func title(_ lang: Lang) -> String { Self.titles[self].map { $0(lang) } ?? rawValue }
}

extension SoundTheme {
    var texts: (title: Phrase, note: Phrase) {
        switch self {
        case .glass: (.themeGlass, .themeGlassNote)
        case .wood: (.themeWood, .themeWoodNote)
        case .pixel: (.themePixel, .themePixelNote)
        case .box: (.themeBox, .themeBoxNote)
        case .string: (.themeString, .themeStringNote)
        case .bubble: (.themeBubble, .themeBubbleNote)
        case .bowl: (.themeBowl, .themeBowlNote)
        case .air: (.themeAir, .themeAirNote)
        }
    }

    func title(_ lang: Lang) -> String { texts.title(lang) }
}

extension SoundAction {
    var texts: (title: Phrase, note: Phrase) {
        switch self {
        case .ask: (.claudeNeedsPermission, .soundAskNote)
        case .done: (.claudeIsDone, .soundDoneNote)
        case .error: (.error, .soundErrorNote)
        case .soon: (.meetingSoon, .soundSoonNote)
        case .last: (.soundLast, .soundLastNote)
        case .begun: (.soundBegun, .soundBegunNote)
        case .offer: (.soundOffer, .soundOfferNote)
        case .recording: (.soundRecording, .soundRecordingNote)
        case .ready: (.summaryReady, .soundReadyNote)
        case .country: (.countryChanged, .soundCountryNote)
        }
    }

    /// The light of the page, from the mock-up.
    var color: Color {
        switch self {
        case .ask: Color(hex: 0xff9b57)
        case .done, .ready: Color(hex: 0x53d49a)
        case .error, .offer, .recording: Color(hex: 0xff5b52)
        case .soon, .last, .begun: Color(Palette.blue)
        case .country: Color(hex: 0xc9a2ff)
        }
    }
}

struct SoundsPage: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, sounds = model.sounds
        PageTitle(title: .sounds, note: .soundsNote, lang: lang)
        SoundPreview(board: model.board, lang: lang).onAppear { model.showSound() }
        themes.padding(.vertical, 14)
        Rows {
            SwitchRow(Phrase.soundsOn(lang), isOn: sounds.isOn) { model.setSounds(isOn: $0) }
            Row(Phrase.soundVolume(lang)) {
                Ruler(name: Phrase.soundVolume(lang), value: sounds.volume, range: SoundSettings.volumeRange) { model.setVolume($0) }
            }
        }
        Flow {
            let titles = [Phrase.playAllSounds(lang), Phrase.stop(lang)]
            TextButton(titles[model.board.isRunning ? 1 : 0], otherTitles: titles) { model.playAllSounds() }
            TextButton(Phrase.shuffleSounds(lang)) { model.shuffleSounds() }
            TextButton(Phrase.restoreSounds(lang)) { model.restoreSounds() }
        }
        .padding(.vertical, 14)
        Rows {
            ForEach(SoundAction.allCases, id: \.self) { SoundRow(model: model, action: $0) }
        }
        Heading(Phrase.allSounds(lang))
        words(.allSoundsNote).padding(.bottom, 10)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: Look.gap)], spacing: Look.gap) {
            ForEach(SoundID.allCases, id: \.self) { sound in
                let title = sound.title(lang)
                Press(name: Phrase.listen(lang) + ": " + title) { model.listen(to: sound) } label: {
                    Line(title).padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 34).modifier(Bordered())
                }
            }
        }
        Heading(Phrase.soundLimits(lang))
        words(.soundLimitsNote)
    }

    private func words(_ phrase: Phrase) -> some View {
        Line(PageTitle.lines(phrase(model.lang)), limit: nil).fixedSize().foregroundStyle(Look.dim).accessibilityLabel(phrase(model.lang))
    }

    /// Four in a row, all of them as high as the highest one beside them.
    private var themes: some View {
        let all = SoundTheme.allCases, columns = 4
        return Grid(horizontalSpacing: Look.gap, verticalSpacing: Look.gap) {
            ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(all[start..<min(start + columns, all.count)], id: \.self) { theme in
                        ThemeCard(theme: theme, lang: model.lang, isOn: theme == model.sounds.theme) { model.select(theme) }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ThemeCard: View {
    var theme: SoundTheme
    var lang: Lang
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        let texts = theme.texts
        Press(name: texts.title(lang), isSelected: isOn, radius: 14, action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Line(texts.title(lang))
                Line(texts.note(lang), size: 12, lineHeight: 16.2, limit: nil).foregroundStyle(Look.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 8))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(CardGround(isOn: isOn))
        }
        .accessibilityHint(texts.note(lang))
    }
}

/// An action: whether it is heard, with which sound and played on what. In a usual window the lists stand under the name.
private struct SoundRow: View {
    var model: SettingsModel
    var action: SoundAction

    private var lang: Lang { model.lang }
    private var title: String { action.texts.title(lang) }
    private var choice: SoundSettings.Choice { model.sounds[action] }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                toggle
                name.frame(minWidth: 230, idealWidth: 230, maxWidth: .infinity, alignment: .leading)
                lists
                listen
            }
            HStack(alignment: .top, spacing: 14) {
                toggle.padding(.top, 4)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 14) {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        listen
                    }
                    HStack(spacing: 8) { lists }
                }
            }
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 12))
    }

    private var toggle: some View {
        Switch(name: title, isOn: choice.isOn) { model.setSound(of: action, isOn: $0) }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(action.color).frame(width: 9, height: 9)
                Line(title, limit: nil)
            }
            Line(action.texts.note(lang), size: 12, lineHeight: 16.2, limit: nil).foregroundStyle(Look.dim)
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(model.sounds.isHeard(action) ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var lists: some View {
        PopUpList(
            name: title + ": " + Phrase.whichSound(lang), choices: SoundID.allCases.map { ($0, $0.title(lang)) }, selected: choice.sound
        ) { model.select($0, for: action) }
        PopUpList(
            name: title + ": " + Phrase.whichTheme(lang),
            choices: [(SoundTheme?.none, Phrase.sameAsTheme(lang))] + SoundTheme.allCases.map { ($0, $0.title(lang)) },
            selected: choice.theme
        ) { model.select($0, for: action) }
    }

    private var listen: some View {
        TextButton(Phrase.listen(lang), name: Phrase.listen(lang) + ": " + title) { model.listen(to: action) }
    }
}

/// The notch as it would light up, with the shape of the sound in it.
private struct SoundPreview: View {
    var board: SoundBoard
    var lang: Lang
    @Environment(\.frozenMs) private var frozenMs
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @Environment(\.forcedStillness) private var forcedStillness

    private static let height = 196.0, notchHeight = 156.0, notchWidth = 420.0

    var body: some View {
        let shown = board.shown, color = shown.action?.color ?? Color(Palette.blue)
        let isStill = forcedStillness ?? systemReducesMotion
        // A picture shows the light.
        let isLit = board.isLit || frozenMs != nil
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .circular)
        VStack(alignment: .leading, spacing: 2) {
            Line((shown.action?.texts.title ?? .justListening)(lang), size: 16, weight: .semibold, lineHeight: 21)
            Line(Self.quoted(shown.pick, lang)).foregroundStyle(Look.dim)
            Spacer(minLength: 0)
            // A picture cannot wait for them.
            Wave(samples: frozenMs == nil ? board.samples : shown.pick.samples(), color: color).frame(height: 64)
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 18, trailing: 24))
        .frame(maxWidth: Self.notchWidth)
        .frame(height: Self.notchHeight)
        .background {
            ZStack {
                shape.fill(color).shadow(color: color, radius: 9).shadow(color: color, radius: 16).opacity(isLit ? 1 : 0.3)
                shape.fill(.black)
                shape.strokeBorder(color, lineWidth: 2).opacity(isLit ? 1 : 0.3)
            }
            // Its upper edge is the edge of the screen.
            .padding(.top, -3)
            .animation(isStill ? nil : .easeOut(duration: isLit ? 0.08 : 0.9), value: isLit)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height, alignment: .top)
        .background(LinearGradient(colors: [Color(hex: 0x39418f), Color(hex: 0x7a6fb8)], startPoint: .top, endPoint: .bottom))
        .clipShape(.rect(cornerRadius: Look.rowRadius, style: .circular))
        .accessibilityElement(children: .combine)
    }

    private static func quoted(_ pick: SoundPick, _ lang: Lang) -> String {
        [pick.sound.title(lang), pick.theme.title(lang)].map { lang == .ru ? "«\($0)»" : "“\($0)”" }.joined(separator: ", ")
    }
}

/// How loud a sound is from its beginning on. All of them have the same length here.
private struct Wave: View {
    var samples: [Float]
    var color: Color

    private static let step = 6.0, seconds = 1.5, full = 0.5, silence = 0.004

    var body: some View {
        Canvas { context, size in
            let peaks = Samples.peaks(samples, count: Int(size.width / Self.step), seconds: Self.seconds)
            for (index, peak) in peaks.enumerated() {
                let height = max(3, min(1, peak / Self.full) * size.height)
                let bar = CGRect(x: Double(index) * Self.step, y: (size.height - height) / 2, width: 3, height: height)
                context.fill(Path(bar), with: .color(color.opacity(peak > Self.silence ? 1 : 0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}
