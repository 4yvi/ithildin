import IthildinKit
import NotchCore
import PixelCore
import SwiftUI

/// The inside of the open notch, under the strip.
struct PanelRoot: View {
    var state: PanelState
    var width: Double

    static let side = 18.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.mode == .card {
                CardView(state: state)
            } else if state.mode == .full {
                FullPanelView(state: state)
            }
        }
        .foregroundStyle(Ink.text)
        .padding(EdgeInsets(top: 10, leading: Self.side, bottom: 16, trailing: Self.side))
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, .dark)
    }
}

/// The main thing with its buttons, and the rest under it.
struct CardView: View {
    var state: PanelState
    @Environment(PanelActions.self) private var actions

    var body: some View {
        if let main = state.items.first {
            let isCard = state.mode == .card, color = Color(main.id.spec.color)
            HStack(spacing: 16) {
                StateIcon(item: main, size: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Line(Text(main.content.title).tracking(-0.18), size: 18, weight: .semibold, lineHeight: 22.5, limit: 2)
                    VStack(alignment: .leading, spacing: 0) {
                        if !main.content.detail.isEmpty { Line(main.content.detail, limit: 3).foregroundStyle(Ink.dim) }
                        if let link = main.content.link { LinkLine(link: link) }
                    }
                    .padding(.top, 2)
                    if let progress = main.content.progress {
                        Blocks(progress: progress, count: 24, color: color).frame(height: 18.85).offset(y: 1.5).padding(.top, 7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isCard || !main.content.buttons.isEmpty {
                HStack(spacing: 8) {
                    ButtonRow(item: main)
                    Spacer(minLength: 0)
                    if isCard { Button(Phrase.dismiss(state.lang)) { actions.dismiss() }.buttonStyle(PanelButtonStyle()) }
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
            // Work goes on in the list of sessions below, no need to say it twice.
            let rest = state.items.dropFirst().filter { isCard || $0.id != .work }
            if !rest.isEmpty {
                Rule()
                ForEach(rest) { OtherRow(item: $0, hasButtons: !isCard) }
            }
        }
    }
}

/// Something that goes on besides the main thing.
struct OtherRow: View {
    var item: PanelState.Item
    var hasButtons: Bool
    @Environment(PanelActions.self) private var actions

    var body: some View {
        HStack(spacing: 11) {
            StateIcon(item: item, size: 18)
            HStack(spacing: 0) {
                Line(item.content.title + " ").layoutPriority(1)
                if item.content.detail.isEmpty, let link = item.content.link {
                    Button { actions.perform(.openLink(link)) } label: { Line(LinkLine.text(link)).foregroundStyle(Ink.dim) }
                        .buttonStyle(.plain).accessibilityAddTraits(.isLink)
                } else {
                    Line(item.content.detail).foregroundStyle(Ink.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasButtons { ButtonRow(item: item, isSmall: true) }
        }
        .frame(height: 38)
    }
}

/// The main thing, the day, the sessions and the bottom line.
struct FullPanelView: View {
    var state: PanelState

    var body: some View {
        if !state.items.isEmpty {
            CardView(state: state)
            Rule()
        }
        if let day = state.day {
            DayHeader(day: day)
            DayView(day: day, lang: state.lang)
        }
        Rule()
        if state.hasClaude { SessionsList(state: state) }
        FooterView(state: state)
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
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.bottom, 6)
    }
}

struct SessionsList: View {
    var state: PanelState

    var body: some View {
        if !state.isClaudeConnected {
            row(mode: "still", Line(Phrase.claudeNotConnected(state.lang)).foregroundStyle(Ink.dim)) { EmptyView() }
        } else if state.sessions.isEmpty {
            row(mode: "still", name("Claude Code", Phrase.sessionIdle(state.lang))) { EmptyView() }
        }
        ForEach(state.sessions.prefix(ContentBuilder.sessionLimit)) { session in
            let spec = session.state.spec
            row(mode: spec.artMode, name(session.name, label(session.state))) {
                if session.state != .idle {
                    if let progress = session.progress { Blocks(progress: progress, count: 7, color: Color(Palette.claude)) }
                    if let mark = session.content.mark { PixelView(content: .mark(mark), size: 15, color: Palette.claude) }
                }
            }
        }
        if state.sessions.count > ContentBuilder.sessionLimit {
            Line(state.texts.more(state.sessions.count - ContentBuilder.sessionLimit)).foregroundStyle(Ink.dim).padding(.leading, 30)
        }
    }

    private func label(_ id: StateID) -> String {
        id == .idle ? Phrase.sessionIdle(state.lang) : id.name(state.lang).lowercased()
    }

    private func name(_ name: String, _ detail: String) -> some View {
        HStack(spacing: 0) {
            Line(name + " ")
            Line(detail).foregroundStyle(Ink.dim).layoutPriority(1)
        }
    }

    private func row(mode: String, _ text: some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 11) {
            PixelView(content: .art(.crab, mode: mode), size: 19, color: Palette.claude).accessibilityHidden(true)
            text
            Spacer(minLength: 0)
            trailing()
        }
        .frame(height: 32)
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
            .buttonStyle(.plain)
        }
        .foregroundStyle(Ink.dim)
        .padding(.top, 6)
    }
}
