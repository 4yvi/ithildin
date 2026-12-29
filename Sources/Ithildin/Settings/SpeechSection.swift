import IthildinKit
import NotchCore
import PixelCore
import RecorderCore
import SwiftUI

/// Which model writes the transcripts, and how they compare.
struct SpeechSection: View {
    var model: SettingsModel

    var body: some View {
        let lang = model.lang, settings = model.settings, facts = model.facts
        Heading(Phrase.speechHeading(lang))
        HStack(spacing: 8) {
            ForEach(SpeechModel.allCases, id: \.self) { speech in
                SpeechCard(
                    title: speech.title, note: note(speech), isOn: speech == settings.speechModel
                ) { model.change { $0.speechModel = speech } }
                .disabled(!facts.speechModels.contains(speech))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        if let files = facts.speechFiles[settings.speechModel], files.hasFailed {
            HStack(spacing: 8) {
                Line(files.text(lang), limit: nil).foregroundStyle(Look.warning).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                TextButton(Phrase.tryAgain(lang), name: Phrase.tryAgain(lang) + ", " + settings.speechModel.title) { model.bringSpeechFiles() }
            }
            .padding(.top, 8)
        }
        // Another transcript by Apple needs it too, whichever model is chosen.
        Rows {
            Row(Phrase.speechLanguage(lang), note: Phrase.speechLanguageNote(lang)) {
                PopUpList(name: Phrase.speechLanguage(lang), choices: languages, selected: settings.speechLanguage) { language in
                    model.change { $0.speechLanguage = language }
                }
            }
        }
        .padding(.top, 8)
        .onAppear { model.loadSpeechLanguages() }
        SpeechChart(lang: lang, chosen: settings.speechModel).padding(.top, 12)
        Line(Phrase.measuredOnRussian(lang), limit: nil).foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        LinkButton(title: Phrase.howWeCompared(lang), name: Phrase.howWeCompared(lang)) { model.openComparison() }
    }

    private func note(_ speech: SpeechModel) -> String {
        let lang = model.lang, size = SpeechComparison.megabytes(speech).map(model.texts.megabytes)
        let about: Phrase = switch speech {
        case .whisper: .byDefault
        case .giga: .forRussian
        case .apple: .partOfMacOS
        }
        let state: String? = if !model.facts.speechModels.contains(speech) {
            Phrase.notInThisBuild(lang)
        } else {
            switch model.facts.speechFiles[speech] {
            case .downloading(let percent): model.texts.downloading(percent)
            case .failed: Phrase.notDownloaded(lang)
            case nil: nil
            }
        }
        return [about(lang), size].compactMap { $0 }.joined(separator: ", ") + (state.map { "\n" + $0 } ?? "")
    }

    /// The one that is chosen is in the list even before the others are known.
    private var languages: [(value: String, title: String)] {
        let chosen = model.settings.speechLanguage, known = Set(model.facts.speechLanguages).union(chosen.isEmpty ? [] : [chosen])
        let named = known.map { (value: $0, title: model.texts.language($0)) }
        return [("", Phrase.systemLanguage(model.lang))] + named.sorted { ($0.title, $0.value) < ($1.title, $1.value) }
    }
}

private struct SpeechCard: View {
    var title: String
    var note: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        // Why it cannot be chosen has to be readable.
        Press(name: title + ", " + note.replacing("\n", with: ", "), isSelected: isOn, radius: 14, sleeping: 0.7, action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Line(title, weight: .medium)
                Line(note, size: 12, lineHeight: 16.2, limit: nil).foregroundStyle(Look.dim)
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity, alignment: .topLeading)
            .modifier(CardGround(isOn: isOn))
        }
    }
}

/// The comparison as in the README, on black like the open notch.
struct SpeechChart: View {
    var lang: Lang
    var chosen: SpeechModel

    /// The icon has whole points for its pixels, or seams would show.
    private static let gap = 10.0, icon = 22.0, name = 104.0, bar = 99.0, percent = 56.0, time = 80.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Self.gap) {
                title(.shorterIsBetter, width: Self.icon + Self.gap + Self.name)
                title(.disagreesWithMajority, width: Self.bar + Self.gap + Self.percent)
                title(.timeForFiftyMinutes, width: nil)
            }
            .padding(.horizontal, 8).padding(.bottom, 6)
            // The rows say what stands above them.
            .accessibilityHidden(true)
            ForEach(SpeechComparison.results, id: \.name) { row($0) }
        }
        .padding(EdgeInsets(top: 12, leading: 6, bottom: 8, trailing: 6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(.black).shadow(color: Color(Palette.green).opacity(0.33), radius: 8) }
        .overlay { shape.strokeBorder(Color(Palette.green), lineWidth: 1).allowsHitTesting(false) }
    }

    private func title(_ phrase: Phrase, width: CGFloat?) -> some View {
        Line(phrase(lang), size: 12, lineHeight: 15.6, limit: nil).foregroundStyle(Ink.dim)
            .fixedSize(horizontal: false, vertical: true).frame(width: width, alignment: .leading)
    }

    private func row(_ result: SpeechComparison.Result) -> some View {
        let texts = Formatters(lang), color = Self.color(result.grade), isChosen = result.model == chosen
        return HStack(spacing: Self.gap) {
            PixelPicture(frame: Art.mic.frame(mode: "still", tick: 0), color: color).frame(width: Self.icon, height: Self.icon)
            VStack(alignment: .leading, spacing: 0) {
                Line(result.name, weight: .semibold, lineHeight: 17)
                Line(Self.word(result.grade)(lang), size: 12, lineHeight: 15.6).foregroundStyle(color)
            }
            .frame(width: Self.name, alignment: .leading)
            CellBar(lit: SpeechComparison.percentCells(result), color: Self.color(SpeechComparison.percentGrade(result))).frame(width: Self.bar)
            Line(texts.percent(result.percent)).frame(width: Self.percent, alignment: .leading)
            CellBar(lit: SpeechComparison.timeCells(result), color: Self.color(SpeechComparison.timeGrade(result))).frame(width: Self.bar)
            Line(texts.seconds(result.seconds)).fixedSize().frame(minWidth: Self.time, alignment: .leading)
        }
        .padding(.bottom, result.model == nil ? 19 : 0)
        .overlay(alignment: .bottomLeading) {
            if result.model == nil {
                Line(Phrase.onlyForComparison(lang), size: 12, lineHeight: 15.6).foregroundStyle(Ink.dim)
                    .padding(.leading, Self.icon + Self.name + 2 * Self.gap)
            }
        }
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isChosen ? .white.opacity(0.12) : .clear, in: .rect(cornerRadius: 9, style: .circular))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(result, texts))
        .accessibilityAddTraits(isChosen ? [.isStaticText, .isSelected] : .isStaticText)
    }

    private func spoken(_ result: SpeechComparison.Result, _ texts: Formatters) -> String {
        let parts = [
            result.name + ", " + Self.word(result.grade)(lang), Phrase.disagreesWithMajority(lang) + ": " + texts.percent(result.percent),
            Phrase.timeForFiftyMinutes(lang) + ": " + texts.seconds(result.seconds)
        ]
        return (parts + (result.model == nil ? [Phrase.onlyForComparison(lang)] : [])).joined(separator: ". ")
    }

    private static func color(_ grade: SpeechComparison.Grade) -> Color {
        switch grade {
        case .best: Color(Palette.green)
        case .fair: Color(Palette.yellow)
        case .poor: Color(Palette.red)
        }
    }

    private static func word(_ grade: SpeechComparison.Grade) -> Phrase {
        switch grade {
        case .best: .gradeBest
        case .fair: .gradeFair
        case .poor: .gradePoor
        }
    }
}

private struct CellBar: View {
    var lit: Int
    var color: Color

    var body: some View {
        Canvas { context, size in
            for index in 0..<SpeechComparison.cells {
                context.fill(Path(CGRect(x: Double(index) * 5, y: 0, width: 4, height: size.height)), with: .color(index < lit ? color : Ink.off))
            }
        }
        .frame(height: 11)
    }
}

/// A still icon of the notch.
private struct PixelPicture: View {
    var frame: PixelFrame
    var color: Color

    var body: some View {
        Canvas { context, size in
            let box = frame.viewBox, scale = min(size.width / box.width, size.height / box.height)
            for rect in frame.rects {
                let place = CGRect(x: (rect.x - box.x) * scale, y: (rect.y - box.y) * scale, width: rect.w * scale, height: rect.h * scale)
                let fill = if case .fixed(let fixed) = rect.color { Color(fixed) } else { color }
                context.fill(Path(place), with: .color(fill))
            }
        }
    }
}
