import AppKit
import NotchCore
import SwiftUI

/// The list of the recordings while it is longer than its place, and while it slides open or shut.
@MainActor @Observable
final class RecordingsScroll {
    private(set) var offset = 0.0
    /// Those at the end that go away while the list slides shut.
    private(set) var leaving: [PanelState.Recording] = []
    /// How much lower the edge of the notch is than it is going to be. What is under the list goes along with it.
    private(set) var shift = 0.0
    @ObservationIgnored private(set) var limit = 0.0
    /// The whole panel, without the strip above it.
    nonisolated static let space = "panel"
    /// In the panel, for the wheel.
    @ObservationIgnored var frame = CGRect.zero
    @ObservationIgnored private var slide: Task<Void, Never>?

    /// As long as the notch moves, and a little more.
    private static let slideTime = Duration.milliseconds(420)

    /// The notch is about to take another height because of the list.
    func beginSlide(leaving: [PanelState.Recording]) {
        slide?.cancel()
        self.leaving = leaving
        slide = Task { [weak self] in
            try? await Task.sleep(for: Self.slideTime)
            if !Task.isCancelled { self?.endSlide() }
        }
    }

    func endSlide() {
        slide?.cancel()
        slide = nil
        if !leaving.isEmpty { leaving = [] }
        if shift != 0 { shift = 0 }
    }

    /// The edge of the notch on its way.
    func edgeMoved(by distance: Double) {
        let new = slide == nil ? 0 : distance
        if new != shift { shift = new }
    }

    func fit(whole: Double, height: Double) {
        limit = max(0, whole - height)
        // The rows that leave may still be on their way up.
        if offset > limit && slide == nil { offset = limit }
    }

    func go(to place: Double, isAnimated: Bool) {
        let place = max(0, min(limit, place))
        if place == offset { return }
        if isAnimated { withAnimation(.timingCurve(0.3, 1, 0.5, 1, duration: 0.36)) { offset = place } } else { offset = place }
    }

    /// Returns what is left of the way at the end of the list.
    func move(by distance: Double) -> Double {
        let place = max(0, min(limit, offset + distance)), rest = offset + distance - place
        if place != offset { offset = place }
        return rest
    }
}

/// The latest recordings with their texts. What does not fit into the height is scrolled.
struct RecordingsList: View {
    static let rowHeight = 34.0

    var recordings: [PanelState.Recording]
    var height: Double
    @Environment(RecordingsScroll.self) private var scroll

    var body: some View {
        // As wide as the widest, so that the titles stand under each other.
        let column = recordings.map { Self.width($0.when) }.max() ?? 0, stays = Set(recordings.map(\.id))
        VStack(spacing: 0) {
            // One list, so that those that leave are the same views as before.
            ForEach(recordings + scroll.leaving.filter { !stays.contains($0.id) }) { recording in
                RecordingLine(recording: recording, column: column).allowsHitTesting(stays.contains(recording.id))
            }
        }
        .offset(y: -scroll.offset)
        .frame(height: height, alignment: .top)
        .overlay(alignment: .top) { edge(isOn: scroll.offset > 0, from: .top) }
        .overlay(alignment: .bottom) {
            edge(isOn: scroll.offset < Double(recordings.count) * Self.rowHeight - height, from: .bottom).offset(y: scroll.shift)
        }
        .clipShape(Window(extra: scroll.shift))
        .contentShape(.rect)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RecordingsScroll.space)) } action: { scroll.frame = $0 }
    }

    /// The list goes on behind this edge.
    private func edge(isOn: Bool, from start: UnitPoint) -> some View {
        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: start, endPoint: start == .top ? .bottom : .top)
            .frame(height: 14).opacity(isOn ? 1 : 0).allowsHitTesting(false)
    }

    private static func width(_ text: String) -> Double {
        // On half a point, as SwiftUI does it.
        let size = (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)])
        return (size.width * 2).rounded(.up) / 2
    }

    private struct Window: Shape {
        var extra: Double

        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height + extra)))
        }
    }
}

private struct RecordingLine: View {
    var recording: PanelState.Recording
    /// The width of the times.
    var column: Double
    @Environment(PanelActions.self) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 11) {
            Line(recording.when).fixedSize().foregroundStyle(Ink.time).frame(width: column, alignment: .leading)
            Line(recording.title).frame(maxWidth: .infinity, alignment: .leading)
            if let note = recording.note {
                Line(note).fixedSize().foregroundStyle(recording.hasFailed ? Ink.red : Ink.dim)
            }
            if !recording.buttons.isEmpty {
                HStack(spacing: 8) {
                    ForEach(recording.buttons, id: \.action) { button in
                        Button(button.title) { actions.perform(button.action) }
                            .buttonStyle(PanelButtonStyle(isSmall: true))
                            .tip(button: button.action, button.title)
                            .accessibilityLabel(button.title + ", " + recording.title)
                    }
                }
            }
        }
        .frame(height: RecordingsList.rowHeight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: column)
    }
}

/// The line under the list, with a small arrow in the middle: down for more, up when there is nothing more.
struct MoreRule: View {
    /// How many are not in the list.
    var hidden: Int
    var texts: Formatters
    @Environment(PanelActions.self) private var actions

    var body: some View {
        HStack(spacing: 4) {
            Ink.line.frame(height: 1)
            Button(label) { actions.toggleRecordings() }.buttonStyle(ArrowButtonStyle(isUp: hidden == 0)).accessibilityLabel(label)
            Ink.line.frame(height: 1)
        }
        // As high as a plain line with its margins, the button reaches over it.
        .frame(height: 25)
    }

    private var label: String {
        hidden == 0 ? Phrase.showFewer(texts.lang) : texts.showMore(min(hidden, ContentBuilder.recordingStep))
    }
}

/// Only the arrow is seen, the label is for VoiceOver.
private struct ArrowButtonStyle: ButtonStyle {
    var isUp: Bool

    func makeBody(configuration: Configuration) -> some View { ArrowButtonBody(configuration: configuration, isUp: isUp) }

    private struct ArrowButtonBody: View {
        let configuration: Configuration
        let isUp: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovering = false

        var body: some View {
            let isLit = isHovering || configuration.isPressed
            Arrow(bend: isUp ? -1 : 1)
                .stroke(isLit ? Ink.text : Ink.faint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 11, height: 5)
                .frame(width: 44, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(configuration.isPressed ? 0.2 : 0.13))
                        .padding(.horizontal, 4).padding(.vertical, 4)
                        .opacity(isLit ? 1 : 0)
                }
                .contentShape(.rect)
                .onHover { isHovering = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isUp)
        }
    }

    private struct Arrow: Shape {
        /// 1 points down, -1 up.
        var bend: Double

        var animatableData: Double {
            get { bend }
            set { bend = newValue }
        }

        func path(in rect: CGRect) -> Path {
            Path { path in
                let depth = rect.height / 2 * bend
                path.move(to: CGPoint(x: rect.minX, y: rect.midY - depth))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + depth))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY - depth))
            }
        }
    }
}

/// Goes along with the edge of the notch while the list above slides.
struct FollowsEdge: ViewModifier {
    @Environment(RecordingsScroll.self) private var scroll

    func body(content: Content) -> some View { content.offset(y: scroll.shift) }
}
