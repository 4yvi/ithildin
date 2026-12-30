import IthildinKit
import NotchCore
import PixelCore
import SwiftUI

/// The inside of the open notch, under the strip.
struct PanelRoot: View {
    var state: PanelState
    var width: Double
    /// How much of the list of the recordings is seen.
    var listHeight: Double

    static let side = 18.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.mode == .card {
                CardView(state: state)
            } else if state.mode == .full {
                FullPanelView(state: state, listHeight: listHeight)
            }
        }
        .foregroundStyle(Ink.text)
        .padding(EdgeInsets(top: 10, leading: Self.side, bottom: 16, trailing: Self.side))
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, .dark)
        .environment(\.shortcutTips, state.shortcuts)
    }
}

/// The main thing with its buttons, and the rest under it.
struct CardView: View {
    var state: PanelState
    @Environment(PanelActions.self) private var actions

    /// A meeting's buttons and a lone button stand on the right, halfway down the text, not in a row of their own.
    static func isBeside(_ item: PanelState.Item) -> Bool {
        [StateID.soon, .last, .begun, .also].contains(item.id) || item.content.buttons.count == 1
    }

    var body: some View {
        if let main = state.items.first {
            let isCard = state.mode == .card, color = Color(main.id.spec.color)
            let isBeside = Self.isBeside(main)
            HStack(spacing: 16) {
                StateIcon(item: main, size: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Line(Text(main.content.title).tracking(-0.18), size: 18, weight: .semibold, lineHeight: 22.5, limit: 2)
                    VStack(alignment: .leading, spacing: 0) {
                        if let quote = main.content.quote {
                            QuoteView(source: main.content.detail, quote: quote, texts: state.texts)
                        } else if !main.content.detail.isEmpty {
                            Line(main.content.detail, limit: 3).foregroundStyle(Ink.dim)
                        }
                        if let link = main.content.link { LinkLine(link: link) }
                    }
                    .padding(.top, 2)
                    if let progress = main.content.progress {
                        HStack(spacing: 10) {
                            Blocks(progress: progress, count: 24, color: color, isGathering: main.id == .trans)
                                .frame(height: 18.85).offset(y: 1.5)
                            // The bar already tells VoiceOver the percentage.
                            if main.id == .trans { Line(Blocks.percent(progress)).foregroundStyle(Ink.dim).accessibilityHidden(true) }
                        }
                        .padding(.top, 7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isBeside { HStack(spacing: 8) { ButtonRow(item: main, isSmall: true) } }
            }
            if isCard || !isBeside && !main.content.buttons.isEmpty {
                HStack(spacing: 8) {
                    if !isBeside { ButtonRow(item: main) }
                    Spacer(minLength: 0)
                    if isCard {
                        Button(Phrase.dismiss(state.lang)) { actions.dismiss() }.buttonStyle(PanelButtonStyle()).tip(of: .panel, Phrase.dismiss(state.lang))
                    }
                }
                .padding(.top, 14)
            }
            if isCard, let seconds = main.id.spec.cardSeconds {
                let left = max(0, min(seconds, state.cardSecondsLeft))
                ZStack {
                    TimeStrip(range: 0..<left, count: seconds).fill(color)
                    TimeStrip(range: left..<seconds, count: seconds).fill(Ink.off)
                }
                .frame(height: 3).padding(.top, 16)
                .accessibilityElement().accessibilityLabel("\(left)")
            }
            let rest = state.items.dropFirst()
            if !rest.isEmpty {
                Rule()
                ForEach(rest) { OtherRow(item: $0, hasButtons: !isCard, texts: state.texts) }
            }
        }
    }
}

/// What Claude wants to do. In one line if it fits, otherwise as a whole with all its lines. Nothing is cut here, and what
/// was cut before is said.
struct QuoteView: View {
    var source: String
    var quote: Quote
    var texts: Formatters

    private var isPlain: Bool { quote.hidden == 0 && quote.rules == nil && !quote.text.contains("\n") }

    var body: some View { words.keptClearOfTips() }

    @ViewBuilder private var words: some View {
        if isPlain {
            ViewThatFits(in: .horizontal) {
                Self.line(source, quote).fixedSize().foregroundStyle(Ink.dim)
                whole
            }
        } else {
            whole
        }
    }

    static func line(_ source: String, _ quote: Quote) -> Line { Line(Formatters.leftToRight(source + ": " + quote.text)) }

    private var whole: some View {
        VStack(alignment: .leading, spacing: 5) {
            Line(Formatters.leftToRight(source)).foregroundStyle(Ink.dim)
            Text(verbatim: Formatters.leftToRight(quote.text)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Ink.text)
                .fixedSize(horizontal: false, vertical: true)
            if quote.hidden > 0 { note(texts.notShown(quote.hidden)).foregroundStyle(Color(Palette.yellow)) }
            if let rules = quote.rules { note(Formatters.leftToRight(rules)).foregroundStyle(Ink.dim) }
        }
        .padding(.bottom, 2)
    }

    private func note(_ text: String) -> some View { Line(text, limit: nil).fixedSize(horizontal: false, vertical: true) }
}

/// Something that goes on besides the main thing.
struct OtherRow: View {
    var item: PanelState.Item
    var hasButtons: Bool
    var texts: Formatters
    @Environment(PanelActions.self) private var actions

    var body: some View {
        if hasButtons, let quote = item.content.quote {
            // Nobody should decide upon half a line.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    StateIcon(item: item, size: 18)
                    Line(item.content.title).frame(maxWidth: .infinity, alignment: .leading)
                    ButtonRow(item: item, isSmall: true)
                }
                .frame(height: 38)
                QuoteView(source: item.content.detail, quote: quote, texts: texts).padding(.leading, 29)
            }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 11) {
            StateIcon(item: item, size: 18)
            HStack(spacing: 0) {
                Line(item.content.title + " ").layoutPriority(1)
                Line(item.content.detail).foregroundStyle(Ink.dim).layoutPriority(0.5)
                if let link = item.content.link {
                    // A long title leaves room for the beginning of the address.
                    LinkLine(link: link).frame(minWidth: 110, alignment: .leading).padding(.leading, item.content.detail.isEmpty ? 0 : 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasButtons { ButtonRow(item: item, isSmall: true) }
        }
        .frame(height: 38)
    }
}

/// The main thing, the day, the sessions, the latest recordings and the bottom line.
struct FullPanelView: View {
    var state: PanelState
    var listHeight: Double

    var body: some View {
        if !state.items.isEmpty {
            CardView(state: state)
            Rule()
        }
        if let hints = state.hints {
            HintSection(hints: hints, lang: state.lang)
            Rule()
        }
        if let day = state.day {
            DayHeader(day: day)
            DayView(day: day, lang: state.lang)
        }
        Rule()
        if state.hasSessions { SessionsList(state: state) }
        if let recorder = state.recorder {
            if state.hasSessions { Rule() }
            RecorderHeader(recorder: recorder)
            if !state.recordings.isEmpty { RecordingsList(recordings: state.recordings, height: listHeight) }
            if state.hiddenRecordings > 0 || state.recordings.count > ContentBuilder.recordingLimit {
                MoreRule(hidden: state.hiddenRecordings, texts: state.texts).modifier(FollowsEdge())
            }
        }
        FooterView(state: state).modifier(FollowsEdge())
    }
}

struct DayHeader: View {
    var day: PanelState.Day
    @Environment(PanelActions.self) private var actions

    var body: some View {
        HStack(spacing: 4) {
            Line(day.title, size: 15, weight: .semibold, lineHeight: 21.75)
            Spacer(minLength: 0)
            ForEach(day.tabs) { tab in
                let isOn = tab.id == day.offset
                Button { actions.select(day: tab.id) } label: {
                    Line(tab.title).fixedSize()
                        .foregroundStyle(isOn ? .white : Ink.dim)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(isOn ? Ink.chip : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(HoverButtonStyle(radius: 6))
                .tip(of: shortcut(tab.id))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.bottom, 6)
    }

    /// The days beside this one have a shortcut, and so has today.
    private func shortcut(_ tab: Int) -> ShortcutAction? {
        guard let place = day.tabs.firstIndex(where: { $0.id == tab }), let now = day.tabs.firstIndex(where: { $0.id == day.offset }) else { return nil }
        return place == now + 1 ? .dayForward : place == now - 1 ? .dayBack : place == 0 && now > 0 ? .today : nil
    }
}

/// The sessions of Claude Code: what they do, or when they were last at work.
struct SessionsList: View {
    var state: PanelState
    @Environment(PanelActions.self) private var actions

    var body: some View {
        if !state.isClaudeConnected {
            row(mode: "still", Line(Phrase.claudeNotConnected(state.lang)).foregroundStyle(Ink.dim)) { EmptyView() }
        }
        ForEach(state.sessions.prefix(ContentBuilder.sessionLimit)) { session in
            row(mode: session.state.spec.artMode, name(session.name, session.detail)) {
                if let progress = session.progress { Blocks(progress: progress, count: 7, color: Color(Palette.claude)) }
                if session.mark == .tick {
                    PixelView(content: .mark(.tick), size: 15, color: Palette.green)
                        .accessibilityElement().accessibilityLabel(StateID.done.name(state.lang))
                } else if let mark = session.mark {
                    PixelView(content: .mark(mark), size: 15, color: Palette.claude)
                }
                if let button = session.button {
                    Button(button.title) { actions.perform(button.action) }
                        .buttonStyle(PanelButtonStyle(isSmall: true))
                        .tip(button: button.action, button.title)
                        .accessibilityLabel(button.title + ", " + session.name)
                }
            }
        }
        if state.sessions.count > ContentBuilder.sessionLimit {
            Line(state.texts.more(state.sessions.count - ContentBuilder.sessionLimit)).foregroundStyle(Ink.dim).padding(.leading, 30)
        }
    }

    private func name(_ name: String, _ detail: String) -> some View {
        HStack(spacing: 5) {
            Line(name)
            Line(detail).fixedSize().foregroundStyle(Ink.dim)
        }
    }

    private func row(mode: String, _ text: some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 11) {
            PixelView(content: .art(.crab, mode: mode), size: 19, color: Palette.claude).accessibilityHidden(true)
            text
            Spacer(minLength: 0)
            trailing()
        }
        .frame(height: 34)
    }
}

/// Records at once, for a call that has not been noticed.
struct RecorderHeader: View {
    var recorder: PanelState.Recorder
    @Environment(PanelActions.self) private var actions

    var body: some View {
        HStack(spacing: 11) {
            Line(recorder.title, size: 15, weight: .semibold, lineHeight: 21.75)
            Spacer(minLength: 0)
            Button { actions.perform(recorder.button.action) } label: {
                HStack(spacing: 7) {
                    Circle().fill(Ink.red).frame(width: 8, height: 8)
                    Text(recorder.button.title)
                }
            }
            .buttonStyle(PanelButtonStyle(isSmall: true))
            .tip(button: recorder.button.action, recorder.button.title)
        }
        .frame(height: 34)
        if let problem = recorder.problem { Line(problem, limit: 2).foregroundStyle(Ink.red).padding(.bottom, 6) }
    }
}

struct FooterView: View {
    var state: PanelState
    @Environment(PanelActions.self) private var actions

    var body: some View {
        HStack(spacing: 18) {
            if let country = state.country {
                HStack(spacing: 8) {
                    if let code = country.code {
                        PixelView(content: .art(.flag, mode: code), size: 18, color: Palette.white)
                    } else {
                        PixelView(content: .mark(.ask), size: 15, color: Palette.grey, isStill: true)
                    }
                    Line(country.text)
                }
            }
            if let sync = state.sync {
                HStack(spacing: 8) {
                    PixelView(content: .art(.syn, mode: sync.isRunning ? "run" : "still"), size: 14, color: Palette.teal)
                    Line(sync.text)
                }
            }
            Spacer(minLength: 0)
            Button { actions.openSettings() } label: {
                Line(Phrase.settings(state.lang)).fixedSize().foregroundStyle(.white).frame(height: 30).contentShape(.rect)
            }
            .buttonStyle(HoverButtonStyle(radius: 8, spread: 8))
            .tip(of: .settings, Phrase.openSettings(state.lang))
        }
        .foregroundStyle(Ink.dim)
        .padding(.top, 6)
    }
}
