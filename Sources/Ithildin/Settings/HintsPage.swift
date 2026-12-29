import HintCore
import IthildinKit
import NotchCore
import SwiftUI

/// Short answers to questions: where they come from and what their cards look like.
struct HintsPage: View {
    var model: SettingsModel

    private var lang: Lang { model.lang }
    private var hints: HintSettings { model.settings.hints }

    var body: some View {
        PageTitle(title: .hints, note: .hintsNote, lang: lang)
        Rows { SwitchRow(Phrase.showHints(lang), isOn: model.settings.enabledParts.contains(.hint)) { model.set(.hint, isOn: $0) } }
        Heading(Phrase.whereClaudeLooks(lang))
        folders
        words(.hintsPrivacy)
        Heading(Phrase.hintCard(lang))
        card
        HintSample(style: CardStyle(color: model.settings.hintColor, glow: hints.glow, lang: lang), length: hints.length, lifeSeconds: hints.lifeSeconds)
            .padding(.top, 12)
        Heading(Phrase.colorAndLight(lang))
        light
        Heading(Phrase.askByVoice(lang))
        Rows {
            Row(Phrase.hotKey(lang), note: Phrase.hotKeyNote(lang)) {
                if hints.hotKey != nil {
                    TextButton(Phrase.remove(lang), name: Phrase.remove(lang) + ", " + Phrase.hotKey(lang)) { model.setHotKey(nil) }
                }
                HotKeyField(hotKey: hints.hotKey, lang: lang, isRecording: model.recordsHotKey, refuse: model.refuseHotKey) { model.setHotKey($0) }
            }
        }
        NoticeLine(text: model.hotKeyProblem?(lang))
        words(.hintsInRussian)
    }

    private func words(_ phrase: Phrase) -> some View {
        Line(PageTitle.lines(phrase(lang)), limit: nil).fixedSize().foregroundStyle(Look.dim).padding(.top, 10).accessibilityLabel(phrase(lang))
    }

    // MARK: - Folders

    private var folders: some View {
        Rows {
            Row(Phrase.mainFolder(lang), note: hints.mainFolder.isEmpty ? Phrase.mainFolderNote(lang) : model.short(hints.mainFolder)) {
                TextButton(Phrase.choose(lang), name: Phrase.choose(lang) + ", " + Phrase.mainFolder(lang)) { model.chooseMainFolder() }
                if !hints.mainFolder.isEmpty {
                    TextButton(Phrase.remove(lang), name: Phrase.remove(lang) + ", " + Phrase.mainFolder(lang)) { model.change { $0.hints.mainFolder = "" } }
                }
            }
            SwitchRow(Phrase.allProjects(lang), note: Phrase.allProjectsNote(lang), isOn: hints.knowsProjects) { isOn in
                model.change { $0.hints.knowsProjects = isOn }
            }
            if hints.knowsProjects {
                ForEach(model.facts.hintProjects.filter { $0.path != hints.mainFolder }) { project in
                    FolderRow(path: model.short(project.path)) {
                        Switch(name: Phrase.allProjects(lang) + ": " + model.short(project.path), isOn: model.isOn(project)) { model.set(project, isOn: $0) }
                    }
                }
            }
            Row(Phrase.otherFolder(lang), note: Phrase.otherFolderNote(lang)) {
                TextButton(Phrase.add(lang), name: Phrase.add(lang) + ", " + Phrase.otherFolder(lang)) { model.addHintFolder() }
            }
            ForEach(hints.folders, id: \.self) { path in
                FolderRow(path: model.short(path)) {
                    TextButton(Phrase.remove(lang), name: Phrase.remove(lang) + ", " + model.short(path)) { model.change { $0.hints.folders.removeAll { $0 == path } } }
                }
            }
            SwitchRow(Phrase.lookDeeper(lang), note: deeperNote, isOn: hints.searchesDeeper) { isOn in
                model.change { $0.hints.searchesDeeper = isOn }
            }
        }
    }

    private var deeperNote: String {
        Phrase.lookDeeperNote(lang) + (model.facts.indexedFiles.map { ". " + model.texts.indexed($0) } ?? "")
    }

    // MARK: - Card

    private var card: some View {
        Rows {
            Row(Phrase.answerLength(lang)) {
                Segments(
                    name: Phrase.answerLength(lang),
                    choices: [(HintLength.short, Phrase.answerShort(lang)), (.normal, Phrase.answerNormal(lang)), (.detailed, Phrase.answerDetailed(lang))],
                    selected: hints.length
                ) { value in model.change { $0.hints.length = value } }
            }
            Row(Phrase.cardLife(lang), note: Phrase.cardLifeNote(lang)) {
                Segments(
                    name: Phrase.cardLife(lang), choices: HintSettings.lives.map { ($0, $0 == 0 ? Phrase.always(lang) : model.texts.life($0)) },
                    selected: hints.lifeSeconds
                ) { value in model.change { $0.hints.lifeSeconds = value } }
            }
            Row(Phrase.timerGlow(lang)) {
                Segments(
                    name: Phrase.timerGlow(lang),
                    choices: [Phrase.glowNone, .glowWeak, .glowNormal, .glowBright].enumerated().map { ($0.offset, $0.element(lang)) }, selected: hints.glow
                ) { value in model.change { $0.hints.glow = value } }
            }
        }
    }

    // MARK: - Colour and light

    private var light: some View {
        let state = StateID.hint, effect = model.settings.effects[state].light ?? Settings.usualHintLight
        return Rows {
            VStack(alignment: .leading, spacing: 0) {
                Line(Phrase.effectColor(lang))
                Line(Phrase.hintColorNote(lang), size: 12, lineHeight: 16.2).foregroundStyle(Look.dim).padding(.bottom, 8)
                ColorRow(
                    name: Phrase.hints(lang), color: model.settings.effects[state].lightColor, usual: model.usualColors(of: state), lang: lang,
                    restores: model.restores, hasTitle: false
                ) { model.setLightColor($0, of: state, tries: $1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 10, leading: 14, bottom: 0, trailing: 12))
            Row(Phrase.lightOfTheNotch(lang), note: effect.title(lang)) {
                TextButton(Phrase.openEffects(lang)) { model.openHintEffects() }
            }
        }
    }
}

/// One of the folders, a step to the right of what it belongs to.
private struct FolderRow<Control: View>: View {
    var path: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            Text(path).font(.system(size: 12, design: .monospaced)).foregroundStyle(Look.dim).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(EdgeInsets(top: 4, leading: 28, bottom: 4, trailing: 12))
        .containerValue(\.isLowRow, true)
    }
}

/// A real card with a made-up answer. Its time runs, and begins again when it is over.
private struct HintSample: NSViewRepresentable {
    var style: CardStyle
    var length: HintLength
    var lifeSeconds: Int
    @Environment(\.frozenMs) private var frozenMs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Holder: NSView {
        var card: HintCardView?
        var again: Task<Void, Never>?
        /// It has come into a window. Without one its time does not begin again.
        var onWindow: () -> Void = {}
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { again?.cancel() } else { onWindow() }
        }
    }

    private func styled() -> CardStyle {
        var style = style
        style.lifeSeconds = lifeSeconds
        return style
    }

    private func sample(_ timer: CardTimer) -> HintCard {
        let sample = DemoWorld.sample(.sql, isRussian: style.lang == .ru)
        return HintCard(id: 0, question: sample.question, body: sample.body.cut(to: length), status: .done, timer: timer)
    }

    private func start(_ holder: Holder, width: Double) {
        holder.again?.cancel()
        let life = Double(lifeSeconds), isStill = frozenMs != nil
        let timer: CardTimer = life == 0 ? .never : isStill ? .paused(left: life * 0.7) : .running(endsAt: Date().addingTimeInterval(life))
        if let card = holder.card {
            card.show(sample(timer), style: styled(), width: width)
        } else {
            let card = HintCardView(sample(timer), style: styled(), width: width, isStill: isStill || reduceMotion, hasButtons: false)
            holder.addSubview(card)
            holder.card = card
        }
        holder.card?.frame = CGRect(x: 0, y: 0, width: width, height: holder.card?.height ?? 0)
        if life == 0 || isStill || holder.window == nil { return }
        holder.again = Task { [weak holder] in
            try? await Task.sleep(for: .seconds(life))
            if let holder, !Task.isCancelled { start(holder, width: width) }
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }

    func updateNSView(_ holder: Holder, context: Context) {
        holder.onWindow = { [weak holder] in if let holder { start(holder, width: Self.width(holder.frame.width)) } }
        start(holder, width: Self.width(holder.frame.width))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Holder, context: Context) -> CGSize? {
        let width = Self.width(proposal.width ?? 0), shown = nsView.card.map { Double($0.frame.width) }
        if shown != width { start(nsView, width: width) }
        return CGSize(width: width, height: nsView.card?.height ?? 0)
    }

    static func dismantleNSView(_ holder: Holder, coordinator: ()) {
        holder.onWindow = {}
        holder.again?.cancel()
    }

    private static func width(_ room: Double) -> Double { room > 0 ? min(420, room) : 420 }
}
