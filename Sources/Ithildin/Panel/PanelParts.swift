import AppKit
import IthildinKit
import NotchCore
import PixelCore
import SwiftUI

extension Color {
    init(_ color: RGBA) { self.init(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: color.a) }
    init(hex: UInt32) { self.init(RGBA(hex: hex)) }
}

/// The greys of the panel, from the mock-up.
enum Ink {
    static let text = Color(hex: 0xf1f1f3), dim = Color(Palette.dim), past = Color(hex: 0x85858f), time = Color(hex: 0xb9b9c4)
    static let faint = Color(hex: 0x7c7c88), line = Color(hex: 0x26262c), off = Color(Palette.off), chip = Color(hex: 0x232329)
    static let button = Color.white.opacity(23.0 / 255), link = Color(hex: 0x7dbdff), red = Color(Palette.red)
    static let linkHover = Color(hex: 0xb5d9ff), linkPressed = Color(hex: 0xdcedff)
}

/// Text that takes exactly as much height as in the mock-up: `lineHeight` for every line of it.
struct Line: View {
    var text: Text
    var size: Double
    var weight: Font.Weight
    var lineHeight: Double
    var limit: Int?

    init(_ text: String, size: Double = 13, weight: Font.Weight = .regular, lineHeight: Double = 18.85, limit: Int? = 1) {
        self.init(Text(text), size: size, weight: weight, lineHeight: lineHeight, limit: limit)
    }

    init(_ text: Text, size: Double = 13, weight: Font.Weight = .regular, lineHeight: Double = 18.85, limit: Int? = 1) {
        self.text = text
        self.size = size
        self.weight = weight
        self.lineHeight = lineHeight
        self.limit = limit
    }

    private var spare: Double {
        let font = NSFont.systemFont(ofSize: size)
        // What SwiftUI gives a line of text by itself.
        return lineHeight - (font.ascender.rounded() + ceil(font.leading - font.descender))
    }

    var body: some View {
        text.font(.system(size: size, weight: weight)).monospacedDigit()
            .lineLimit(limit).truncationMode(.tail)
            .lineSpacing(max(0, spare))
            .padding(.vertical, spare / 2)
    }
}

extension View {
    /// A line a little lower than the usual underline, as in the mock-up. It has the colour of the text.
    func underlined(_ isOn: Bool = true) -> some View {
        overlay(alignment: Alignment(horizontal: .leading, vertical: .lastTextBaseline)) {
            if isOn { Rectangle().frame(height: 1).offset(y: 4) }
        }
    }
}

/// A web address. A long one is cut short with an ellipsis, a click opens the whole of it.
struct LinkLine: View {
    var link: String
    var lineHeight = 18.85
    @Environment(PanelActions.self) private var actions

    static func text(_ link: String) -> String { link.range(of: "://").map { String(link[$0.upperBound...]) } ?? link }

    var body: some View {
        Button { actions.perform(.openLink(link)) } label: {
            Line(Self.text(link), lineHeight: lineHeight)
        }
        .buttonStyle(LinkButtonStyle())
        .tip(button: .openLink(link), link)
        .accessibilityAddTraits(.isLink)
    }
}

/// Text that leads somewhere: underlined, and lit up with a soft ground under the pointer. Nothing around it moves.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkButtonBody(configuration: configuration)
    }

    private struct LinkButtonBody: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovering = false

        var body: some View {
            let isPressed = configuration.isPressed, isLit = isHovering || isPressed
            configuration.label
                .underlined()
                .foregroundStyle(isPressed ? Ink.linkPressed : isHovering ? Ink.linkHover : Ink.link)
                .background {
                    // Wider than the text, and drawn behind it, so it takes no room.
                    RoundedRectangle(cornerRadius: 5).fill(Ink.link.opacity(isPressed ? 0.24 : 0.15))
                        .padding(.horizontal, -5).padding(.vertical, -1)
                        .opacity(isLit ? 1 : 0)
                }
                .contentShape(.rect)
                .onHover { isHovering = $0 }
                .pointerStyle(.link)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovering)
        }
    }
}

/// A row of squares, the first of them lit.
struct Blocks: View {
    var progress: Double
    var count: Int
    var color: Color
    /// Pixels fly in and build the next one.
    var isGathering = false

    static func percent(_ progress: Double) -> String { "\(Int((progress * 100).rounded()))%" }

    var body: some View {
        let lit = max(0, min(count, Int((progress * Double(count) + 0.5).rounded(.down))))
        ZStack {
            BlockShape(range: 0..<lit).fill(color)
            BlockShape(range: lit..<count).fill(Ink.off)
        }
        .frame(width: BlockGathering.width(count), height: 8)
        .overlay { if isGathering { GatheringPixels(gathering: BlockGathering(lit: lit, count: count)).allowsHitTesting(false) } }
        .accessibilityElement()
        .accessibilityLabel(Self.percent(progress))
    }

    private struct BlockShape: Shape {
        var range: Range<Int>

        func path(in rect: CGRect) -> Path {
            Path { path in
                for index in range { path.addRect(CGRect(x: Double(index) * BlockGathering.step, y: 0, width: BlockGathering.block, height: rect.height)) }
            }
        }
    }
}

/// The time a card has left: a dash for each second.
struct TimeStrip: Shape {
    var range: Range<Int>
    var count: Int

    func path(in rect: CGRect) -> Path {
        let width = (rect.width - 2 * Double(count - 1)) / Double(count)
        return Path { path in
            for index in range { path.addRect(CGRect(x: Double(index) * (width + 2), y: 0, width: width, height: rect.height)) }
        }
    }
}

struct Rule: View {
    var body: some View { Ink.line.frame(height: 1).padding(.top, 13).padding(.bottom, 11) }
}

/// The icon of a state in the panel.
struct StateIcon: View {
    var item: PanelState.Item
    var size: Double
    @Environment(PanelVoice.self) private var voice

    var body: some View {
        let spec = item.id.spec
        PixelView(content: content(spec), size: size, color: item.content.iconColor ?? spec.iconColor ?? spec.color, isStill: item.id == .rec)
            .accessibilityHidden(true)
    }

    private func content(_ spec: StateSpec) -> PixelView.Content {
        if item.id == .rec, let frame = voice.frame { return .voice(frame, art(spec)) }
        return .art(art(spec), mode: item.content.artMode ?? spec.artMode)
    }

    private func art(_ spec: StateSpec) -> Art { spec.art == .mic && item.content.iconColor != nil ? .hmic : spec.art }
}

struct PanelButtonStyle: ButtonStyle {
    /// The colour of the main button.
    var fill: Color?
    var isSmall = false

    func makeBody(configuration: Configuration) -> some View {
        PanelButtonBody(configuration: configuration, fill: fill, isSmall: isSmall)
    }

    private struct PanelButtonBody: View {
        let configuration: Configuration
        let fill: Color?
        let isSmall: Bool
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(fill == nil ? Ink.text : .black)
                .padding(.horizontal, isSmall ? 10 : 12)
                .frame(height: isSmall ? 28 : 32)
                .background(fill ?? Ink.button, in: .rect(cornerRadius: 8))
                .overlay { if isHovering || configuration.isPressed { Color.white.opacity(configuration.isPressed ? 0.28 : 0.15).clipShape(.rect(cornerRadius: 8)) } }
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}

/// The buttons of a state.
struct ButtonRow: View {
    var item: PanelState.Item
    var isSmall = false
    @Environment(PanelActions.self) private var actions
    @Environment(PanelScroll.self) private var scroll

    var body: some View {
        ForEach(Array(item.content.buttons.prefix(isSmall && item.content.quote == nil ? 2 : 9).enumerated()), id: \.offset) { index, button in
            Button(button.title) { actions.perform(button.action) }
                .buttonStyle(PanelButtonStyle(fill: index == 0 && !Self.isQuiet(button) ? Color(item.id.spec.color) : nil, isSmall: isSmall))
                .tip(button: button.action, button.title)
                .background { if case .allow = button.action { place } }
                .accessibilityLabel(button.label ?? button.title)
        }
    }

    /// Whether the owner can see it decides whether a shortcut may answer.
    private var place: some View {
        Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RecordingsScroll.space)) } action: { scroll.request = $0 }
    }

    /// Going to another program answers nothing, and neither does being there already: they do not call for a click.
    private static func isQuiet(_ button: StateButton) -> Bool {
        switch button.action {
        case .openHost, .alreadyHere: true
        default: false
        }
    }
}

/// A lighter ground under the pointer.
struct HoverGround: ViewModifier {
    var color: Color
    var radius: Double
    var spread = 0.0
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background { if isHovering { RoundedRectangle(cornerRadius: radius).fill(color).padding(.horizontal, -spread) } }
            .onHover { isHovering = $0 }
    }
}
