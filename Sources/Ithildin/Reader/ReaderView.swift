import NotchCore
import RecorderCore
import SwiftUI

/// The texts of a recording, in a window like that of the settings.
struct ReaderView: View {
    var model: ReaderModel
    /// The buttons of the window. Nothing for a picture.
    var window = WindowActions()

    var body: some View {
        GlassFrame(title: model.title, detail: model.detail, lang: model.lang, window: window) {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    tools(isNarrow: false)
                    tools(isNarrow: true)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                versions
                notices
                Look.line.frame(height: 1)
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                Look.line.frame(height: 1)
                files.padding(.horizontal, 14).padding(.vertical, 12)
            }
            .background(Look.panel)
            .clipShape(.rect(cornerRadius: Look.panelRadius, style: .circular))
        }
    }

    // MARK: - Above the text

    private func tools(isNarrow: Bool) -> some View {
        let lang = model.lang, isCopied = model.copied == model.tab
        let name = (model.tab == .summary ? Phrase.copySummary : .copyTranscript)(lang)
        let title = isNarrow ? Phrase.copy(lang) : name
        return HStack(spacing: 10) {
            Segments(
                name: model.title, choices: [(.summary, Phrase.summary(lang)), (.transcript, Phrase.transcript(lang))], selected: model.tab
            ) { model.show($0) }
            TextButton(
                isCopied ? Phrase.copied(lang) : title, name: isCopied ? Phrase.copied(lang) : name,
                icon: isCopied ? .tick : .copy, otherTitles: [title, Phrase.copied(lang)]
            ) { model.copyAll() }
            .disabled(!model.canCopy)
            Spacer(minLength: 0)
        }
    }

    /// Which transcript it is, and the way to another one.
    @ViewBuilder private var versions: some View {
        let lang = model.lang
        if model.hasVersions && model.tab == .transcript {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        authors
                        Spacer(minLength: 0)
                        again
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        authors
                        again
                    }
                }
                if let gap = model.gap { Line(gap, limit: nil).foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true) }
                if let wish = model.wish, let text = model.wishText {
                    HStack(spacing: 8) {
                        Line(text, limit: nil).foregroundStyle(wish.isActive ? Look.dim : Look.warning)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        Spacer(minLength: 0)
                        if !wish.isActive && model.gap == nil {
                            TextButton(Phrase.tryAgain(lang)) { model.transcribeAgain(with: wish.model) }
                        }
                        TextButton((wish.isActive ? Phrase.stop : .dismiss)(lang)) { model.forgetAnother() }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 12)
        } else if model.hasVersions && model.versions.count > 1 {
            Line(Phrase.summaryOfTheFirst(lang), limit: nil).foregroundStyle(Look.dim)
                .padding(.horizontal, 14).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var authors: some View {
        if model.versions.count > 1 {
            Segments(name: Phrase.transcripts(model.lang), choices: model.versions, selected: model.version) { model.choose($0) }
        } else {
            Line(model.versions.first?.title ?? "").fixedSize().foregroundStyle(Look.dim)
        }
    }

    private var again: some View {
        MenuButton(title: Phrase.transcribeAgain(model.lang), choices: model.models) { model.transcribeAgain(with: $0) }
            .disabled(model.gap != nil || model.wish?.isActive == true)
            .help(model.gap ?? "")
    }

    @ViewBuilder private var notices: some View {
        let isBeginning = if case .page(let page) = model.content { !page.isWhole } else { false }
        if let text = model.notice ?? (isBeginning ? Phrase.onlyTheBeginning(model.lang) : nil) {
            NoticeLine(text: text).padding(.top, -10).padding(.horizontal, 14).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .page(let page): ReaderText(page: page, name: (model.tab == .summary ? Phrase.summary : .transcript)(model.lang))
        case .message(let message):
            VStack(spacing: 4) {
                Line(message.title, weight: .semibold, limit: nil)
                if let detail = message.detail { Line(detail, limit: 6).foregroundStyle(Look.dim) }
                if let button = message.button { TextButton(button(model.lang)) { model.transcribe() }.padding(.top, 12) }
            }
            .multilineTextAlignment(.center).padding(24).frame(maxWidth: 460)
        }
    }

    // MARK: - Below it

    private var files: some View {
        HStack(spacing: 8) {
            ForEach([Speaker.me, .others], id: \.self) { side in
                let title = (side == .me ? Phrase.myVoice : .others)(model.lang), silence = model.silence(side)
                TextButton(title, name: [title, silence].compactMap(\.self).joined(separator: ", "), icon: .sound) { model.play(side) }
                    .disabled(silence != nil)
                    .help(silence ?? "")
            }
            // Both sides are deleted together.
            if let silence = model.silence(.me), silence == model.silence(.others), model.facts != nil {
                ViewThatFits(in: .horizontal) {
                    Line(silence).fixedSize().foregroundStyle(Look.dim).padding(.leading, 4)
                    // In a narrow window it is under the pointer only.
                    Color.clear.frame(width: 0, height: 1)
                }
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            TextButton(Phrase.openRecordingFolder(model.lang), icon: .folder) { model.openFolder() }
        }
    }
}
