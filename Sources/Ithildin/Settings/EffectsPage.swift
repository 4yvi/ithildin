import IthildinKit
import LightCore
import NotchCore
import SwiftUI

extension OwnBurst {
    func title(_ lang: Lang) -> String { if case .effect(let effect) = self { effect.title(lang) } else { Phrase.noFlash(lang) } }
}

extension LastingLight {
    func title(_ lang: Lang) -> String { if case .work(let effect) = self { effect.title(lang) } else { Phrase.lightBlink(lang) } }
}

/// How the notch lights up: what happens above, the light of it below.
struct EffectsPage: View {
    var model: SettingsModel

    private var lang: Lang { model.lang }

    var body: some View {
        PageTitle(title: .effects, note: .effectsNote, lang: lang)
        TabList(model: model)
        header
        Group {
            switch model.tab {
            case .all: everything
            case .state(let state): choices(state)
            }
        }
        // Another subject, other pictures.
        .id(model.tab)
    }

    private var header: some View {
        HStack(spacing: 8) {
            EffectTabIcon(tab: model.tab, country: model.country).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Line(model.tab.title(lang), size: 15, weight: .semibold, lineHeight: 20)
                if let group = model.tab.group { Line(group(lang)).foregroundStyle(Look.dim) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if model.isChanged(model.tab) {
                let title = Phrase.restoreSounds(lang)
                TextButton(title, name: title + ": " + model.tab.name(lang)) { model.restoreEffects() }
            }
        }
        // The button comes and goes, the cards stay where they are.
        .frame(height: 30)
        .padding(.top, 18)
    }

    @ViewBuilder private var everything: some View {
        words(.allEffectNote).padding(.top, 4).padding(.bottom, 10)
        Cards {
            ForEach(Array(BurstEffect.allCases.enumerated()), id: \.element) { index, effect in
                PictureCard(title: effect.title(lang), isOn: model.settings.burst == effect) { model.select(effect) } picture: {
                    EffectPreview(subject: .burst(effect), index: index)
                }
            }
        }
        Rows {
            SwitchRow(Phrase.differentEveryTime(lang), note: Phrase.randomEffectNote(lang), isOn: model.settings.picksRandomBurst) { isOn in
                model.change { $0.picksRandomBurst = isOn }
            }
        }
        .padding(.top, 14)
        Heading(Phrase.forAllEffects(lang))
        Rows {
            Row(Phrase.reach(lang)) {
                Segments(
                    name: Phrase.reach(lang),
                    choices: [(Reach.notch, Phrase.reachContour(lang)), (.near, Phrase.reachNearby(lang)), (.edge, Phrase.reachEdge(lang))],
                    selected: model.settings.reach
                ) { value in model.changeLight { $0.reach = value } }
            }
            Row(Phrase.speed(lang)) {
                Ruler(name: Phrase.speed(lang), value: model.settings.speed, range: Settings.speedRange) { value in
                    model.changeLight { $0.speed = value }
                }
            }
            SwitchRow(Phrase.shade(lang), note: Phrase.shadeNote(lang), isOn: model.settings.hasShade) { isOn in
                model.change { $0.hasShade = isOn }
            }
        }
    }

    @ViewBuilder private func choices(_ state: StateID) -> some View {
        NoticeLine(text: model.whyDark(state)?(lang))
        if state == .hint {
            // They are never news, and their colour is that of the microphone and of the cards too.
            words(.hintLightNote).padding(.top, 4).padding(.bottom, 10)
            Cards { hintLights }
        } else {
            all(of: state)
        }
    }

    @ViewBuilder private func all(of state: StateID) -> some View {
        if state.lasts {
            Heading(Phrase.whileItLasts(lang)).padding(.top, -12)
            if state == .begun { words(.calmLightNote).padding(.bottom, 10) }
            ColorRow(
                name: Phrase.whileItLasts(lang), color: model.settings.effects[state].lightColor, usual: model.usualColors(of: state), lang: lang,
                restores: model.restores
            ) { model.setLightColor($0, of: state, tries: $1) }
            Cards { lights(of: state) }
        }
        Heading(Phrase.whenItComes(lang)).padding(.top, state.lasts ? 0 : -12)
        if let note = Self.repeating(state) { words(note).padding(.bottom, 10) }
        // Without a flash only news still need the colour, for their outline.
        if !state.lasts || model.settings.burstCount(of: state) > 0 {
            ColorRow(
                name: Phrase.whenItComes(lang), color: model.settings.effects[state].burstColor, usual: model.usualColors(of: state), lang: lang,
                restores: model.restores
            ) { model.setBurstColor($0, of: state, tries: $1) }
        }
        Cards { flashes(of: state) }
    }

    private var hintLights: some View {
        let chosen = model.settings.effects[.hint].light ?? Settings.usualHintLight, colors = [model.settings.hintColor]
        // They have no progress to show.
        return ForEach(WorkEffect.allCases.filter { $0 != .meter }, id: \.self) { effect in
            PictureCard(title: effect.title(lang), isOn: chosen == .work(effect)) {
                model.setLight(.work(effect) == Settings.usualHintLight ? nil : .work(effect), of: .hint)
            } picture: {
                EffectPreview(subject: .lasting(.run, effect, hasProgress: false), index: 0, colors: colors)
            }
        }
    }

    @ViewBuilder private func lights(of state: StateID) -> some View {
        let chosen = model.settings.effects[state].light, colors = model.lightColors(of: state)
        // Only these know how far they have come.
        let hasProgress = state.spec.motion == .run
        PictureCard(title: Phrase.asDesigned(lang), isOn: chosen == nil) { model.setLight(nil, of: state) } picture: {
            EffectPreview(subject: .lasting(state.spec.motion, Shine.usualWork, hasProgress: hasProgress), index: 0, colors: colors)
        }
        ForEach(LastingLight.allCases, id: \.self) { light in
            PictureCard(title: light.title(lang), isOn: chosen == light) { model.setLight(light, of: state) } picture: {
                switch light {
                case .blink: EffectPreview(subject: .lasting(.blink, Shine.usualWork, hasProgress: hasProgress), index: 0, colors: colors)
                case .work(let effect): EffectPreview(subject: .lasting(.run, effect, hasProgress: hasProgress), index: 0, colors: colors)
                }
            }
        }
    }

    @ViewBuilder private func flashes(of state: StateID) -> some View {
        let chosen = model.settings.effects[state].burst, colors = model.burstColors(of: state), isUsual = state.spec.bursts > 0
        if isUsual {
            PictureCard(title: Phrase.sameAsAll(lang), isOn: chosen == nil) { model.setBurst(nil, of: state) } picture: {
                EffectPreview(subject: .burst(model.settings.burst), index: 0, colors: colors)
            }
        }
        // Some come without a flash until they get one.
        PictureCard(title: Phrase.noFlash(lang), isOn: chosen == .off || !isUsual && chosen == nil) {
            model.setBurst(isUsual ? .off : nil, of: state)
        } picture: {
            EffectPreview(subject: .dark, index: 1, colors: colors)
        }
        ForEach(Array(BurstEffect.allCases.enumerated()), id: \.element) { index, effect in
            PictureCard(title: effect.title(lang), isOn: chosen == .effect(effect)) { model.setBurst(.effect(effect), of: state) } picture: {
                EffectPreview(subject: .burst(effect), index: index + 2, colors: colors)
            }
        }
    }

    private static func repeating(_ state: StateID) -> Phrase? {
        if state == .last || state == .begun { return .repeatsUntilJoined }
        return state.spec.repeatSeconds == nil ? nil : .repeatsUntilAnswered
    }

    private func words(_ phrase: Phrase) -> some View {
        Line(PageTitle.lines(phrase(lang)), limit: nil).fixedSize().foregroundStyle(Look.dim).accessibilityLabel(phrase(lang))
    }
}

/// Everything the notch can light up for: a column for a part or two of them.
private struct TabList: View {
    var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            button(.all)
            HStack(alignment: .top, spacing: EffectTab.gap) {
                ForEach(EffectTab.columns, id: \.self) { parts in
                    VStack(alignment: .leading, spacing: 10) { ForEach(parts.filter { $0 != .hint || model.facts.hasHints }, id: \.self, content: group) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(EffectTab.margin)
        .background(Look.card, in: .rect(cornerRadius: Look.rowRadius, style: .circular))
    }

    private func group(_ part: Part) -> some View {
        let title = EffectTab.group(part)(model.lang)
        return VStack(alignment: .leading, spacing: 1) {
            Line(title, size: 12, lineHeight: 16.2).foregroundStyle(Look.dim).padding(.leading, EffectTab.padding).padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(EffectTab.states(of: part), id: \.self) { button(.state($0)) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func button(_ tab: EffectTab) -> some View {
        let isOn = tab == model.tab, isChanged = model.isChanged(tab)
        return Press(
            name: tab.name(model.lang), value: isChanged ? Phrase.effectChanged(model.lang) : nil, isSelected: isOn, radius: 8
        ) { model.select(tab) } label: {
            HStack(spacing: EffectTab.padding) {
                EffectTabIcon(tab: tab, country: model.country).overlay(alignment: .topTrailing) {
                    if isChanged { Circle().fill(.white).stroke(.black, lineWidth: 1.5).frame(width: 7, height: 7).offset(x: 3, y: -3) }
                }
                Line(tab.title(model.lang)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, EffectTab.padding).frame(height: 27)
            .modifier(Lit(radius: 8))
            .background(isOn ? Look.on : .clear, in: .rect(cornerRadius: 8, style: .circular))
        }
    }
}

/// The icon of the notch in the colour of its light.
private struct EffectTabIcon: View {
    var tab: EffectTab
    var country: String?

    var body: some View {
        switch tab {
        case .all: SettingsIconView(icon: .spark, size: EffectTab.icon, isBright: true)
        case .state(let state):
            let spec = state.spec
            PixelView(
                content: .art(spec.art, mode: spec.art == .flag ? country ?? "NL" : spec.artMode), size: EffectTab.icon, color: spec.color, isStill: true
            )
        }
    }
}
