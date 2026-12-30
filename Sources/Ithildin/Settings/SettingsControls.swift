import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// The colours and the sizes of the window, from the clear theme of the mock-up.
enum Look {
    static let text = Color(hex: 0xf0f0f2), dim = Color.white.opacity(0.58), warning = Color(hex: 0xd79a35)
    static let panel = Color(hex: 0x080a0c), side = Color(RGBA(hex: 0x050505, alpha: 0.82))
    static let fill = Color.white.opacity(0.08), card = Color.white.opacity(0.045), line = Color.white.opacity(0.08)
    static let on = Color.white.opacity(0.2), edge = Color.white.opacity(0.16), green = Color(hex: 0x4fae60)
    static let accent = Color(Palette.claude), link = Color(hex: 0x7dbdff), brightLink = Color(hex: 0xcbe4ff)
    static let tint = RGBA(hex: 0x05080a, alpha: 0.62)
    static let windowRadius = 22.0, sideRadius = 22.0, panelRadius = 20.0, sideWidth = 264.0
    static let rowRadius = 14.0
    /// A thing of this width fits into the page three times.
    static let cardWidth = 146.0, gap = 9.0
}

/// Whether the owner is on the keyboard. A click must not leave a frame around what was clicked.
@MainActor @Observable
final class KeyboardFocus {
    var isVisible = false
}

/// What the pointer does with a thing that can be pressed. The label reads it and gets lighter, without any colour.
enum Touch {
    case none, hover, down

    /// How much white comes over the ground, and around it.
    var light: Double { [.none: 0, .hover: 0.1, .down: 0.2][self] ?? 0 }
    var rim: Double { [.none: 0, .hover: 0.3, .down: 0.45][self] ?? 0 }
}

extension EnvironmentValues {
    @Entry var touch = Touch.none
}

/// The light under the pointer. Nothing at rest, and it takes no room.
struct Lit: ViewModifier {
    var radius: Double
    @Environment(\.touch) private var touch

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        content
            .background(.white.opacity(touch.light), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(touch.rim), lineWidth: 1).allowsHitTesting(false) }
    }
}

/// Everything that can be pressed: with the pointer, with Space or Return, and by VoiceOver.
struct Press<Label: View>: View {
    var name: String
    var value: String?
    var isSelected = false
    var isSwitch = false
    var isLink = false
    var radius = 8.0
    /// How much is left of it while it cannot be pressed.
    var sleeping = 0.4
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @FocusState private var isFocused: Bool
    @State private var isHovering = false
    @GestureState private var isDown = false
    @Environment(KeyboardFocus.self) private var keyboard: KeyboardFocus?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var touch: Touch { !isEnabled || !isHovering ? .none : isDown ? .down : .hover }

    private var traits: AccessibilityTraits {
        var traits: AccessibilityTraits = isLink ? .isLink : .isButton
        if isSwitch { traits.formUnion(.isToggle) }
        if isSelected { traits.formUnion(.isSelected) }
        return traits
    }

    var body: some View {
        label()
            .foregroundStyle(touch == .none ? Look.text : .white)
            .environment(\.touch, touch)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: touch)
            .contentShape(.rect)
            .onTapGesture { if isEnabled { action() } }
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isDown) { _, isDown, _ in isDown = true })
            .onHover { isHovering = $0 }
            .opacity(isEnabled ? 1 : sleeping)
            .focusable(isEnabled)
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                action()
                return .handled
            }
            .overlay { if isFocused && keyboard?.isVisible == true { FocusRing(radius: radius) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(value ?? "")
            .accessibilityAddTraits(traits)
            .accessibilityAction { if isEnabled { action() } }
    }
}

struct FocusRing: View {
    var radius: Double

    var body: some View {
        RoundedRectangle(cornerRadius: radius + 3).stroke(.white, lineWidth: 2).padding(-3).allowsHitTesting(false)
    }
}

// MARK: - Controls

struct Switch: View {
    var name: String
    var isOn: Bool
    var set: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Press(name: name, value: isOn ? "1" : "0", isSwitch: true, radius: 11) { set(!isOn) } label: {
            SwitchGround(color: isOn ? Look.green : Look.on)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.4), radius: 1, y: 1).frame(width: 18, height: 18).padding(2)
                }
                .frame(width: 38, height: 22)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOn)
        }
    }
}

private struct SwitchGround: View {
    var color: Color
    @Environment(\.touch) private var touch

    var body: some View {
        // It has no frame, so it gets twice the light.
        Capsule().fill(color).overlay { Capsule().fill(.white.opacity(touch.light * 2)) }
    }
}

/// One of a few, side by side.
struct Segments<Value: Hashable>: View {
    var name: String
    var choices: [(value: Value, title: String)]
    var selected: Value
    var set: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let isOn = choice.value == selected
                Press(name: choice.title, isSelected: isOn, radius: 7) { set(choice.value) } label: {
                    Line(choice.title).fixedSize().padding(.horizontal, 10).frame(height: 26)
                        .modifier(Lit(radius: 7))
                        .background(isOn ? Look.on : .clear, in: .rect(cornerRadius: 7, style: .circular))
                }
            }
        }
        .padding(2)
        .background(Look.fill, in: .rect(cornerRadius: 9, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Whole numbers on a line.
struct Ruler: View {
    var name: String
    var value: Double
    var range: ClosedRange<Double>
    var set: (Double) -> Void
    @FocusState private var isFocused: Bool
    @Environment(KeyboardFocus.self) private var keyboard: KeyboardFocus?

    static let width = 170.0, knob = 16.0
    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        let place = Self.knob / 2 + (Self.width - Self.knob) * (value - range.lowerBound) / span
        ZStack(alignment: .leading) {
            Capsule().fill(Color(hex: 0x3b3b3b)).strokeBorder(Color(hex: 0x858585), lineWidth: 1)
            Capsule().fill(Look.accent).frame(width: place)
            Capsule().strokeBorder(Color(hex: 0x858585), lineWidth: 1).frame(width: place).mask(alignment: .leading) {
                Rectangle().padding(.trailing, 4)
            }
        }
        .frame(width: Self.width, height: 8)
        .overlay(alignment: .leading) {
            Circle().fill(Look.accent).frame(width: Self.knob, height: Self.knob).offset(x: place - Self.knob / 2)
        }
        .frame(height: 30)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            move(to: range.lowerBound + (drag.location.x - Self.knob / 2) / (Self.width - Self.knob) * span)
        })
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) { press in
            move(to: value + ([.leftArrow, .downArrow].contains(press.key) ? -5 : 5))
            return .handled
        }
        .overlay { if isFocused && keyboard?.isVisible == true { FocusRing(radius: 8).padding(.vertical, 5) } }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { move(to: $0) }), in: range, step: 5) { Text(name) }
        }
    }

    private func move(to new: Double) {
        let new = max(range.lowerBound, min(range.upperBound, new.rounded()))
        if new != value { set(new) }
    }
}

/// One of a list that opens as a menu.
struct PopUpList<Value: Hashable>: View {
    var name: String
    var choices: [(value: Value, title: String)]
    var selected: Value
    var set: (Value) -> Void
    @State private var anchor = MenuAnchor()

    /// As wide as the longest title needs, so that nothing jumps.
    private var width: Double {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let longest = choices.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(220, longest + 36)
    }

    var body: some View {
        let index = choices.firstIndex { $0.value == selected } ?? 0, title = choices.isEmpty ? "" : choices[index].title
        Press(name: name, value: title) { open(index) } label: {
            HStack(spacing: 4) {
                Line(title)
                Spacer(minLength: 0)
                MenuArrow()
            }
            .padding(.leading, 14).padding(.trailing, 5)
            .frame(width: width, height: 30)
            .background { MenuAnchorView(anchor: anchor) }
            .modifier(Bordered())
        }
        .accessibilityHint(choices.map(\.title).joined(separator: ", "))
        .accessibilityAdjustableAction { direction in
            let next = index + (direction == .increment ? 1 : -1)
            if choices.indices.contains(next) { set(choices[next].value) }
        }
    }

    private func open(_ index: Int) {
        anchor.open(titles: choices.map(\.title), selected: index) { set(choices[$0].value) }
    }
}

/// Something to do in one of a few ways. Those that are not possible can be seen, but not chosen.
struct MenuButton<Value>: View {
    var title: String
    var choices: [(value: Value, title: String, isPossible: Bool)]
    var pick: (Value) -> Void
    @State private var anchor = MenuAnchor()

    var body: some View {
        TextButton(title, isMenu: true, action: open).background { MenuAnchorView(anchor: anchor) }
            .accessibilityHint(choices.map(\.title).joined(separator: ", "))
    }

    private func open() {
        let sleeping = Set(choices.indices.filter { !choices[$0].isPossible })
        anchor.open(titles: choices.map(\.title), selected: nil, sleeping: sleeping) { pick(choices[$0].value) }
    }
}

private struct MenuArrow: View {
    var body: some View {
        Path { $0.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 4), CGPoint(x: 8, y: 0)]) }
            .stroke(Look.text, lineWidth: 1.2).frame(width: 8, height: 4)
    }
}

/// Where the menu of a list opens.
@MainActor
final class MenuAnchor: NSObject {
    fileprivate weak var view: NSView?
    private var pick: (Int) -> Void = { _ in }

    fileprivate func open(titles: [String], selected: Int?, sleeping: Set<Int> = [], pick: @escaping (Int) -> Void) {
        guard let view else { return }
        self.pick = pick
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(picked), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == selected ? .on : .off
            item.isEnabled = !sleeping.contains(index)
            menu.addItem(item)
        }
        menu.minimumWidth = view.bounds.width
        menu.popUp(positioning: selected.flatMap { menu.item(at: $0) }, at: CGPoint(x: 0, y: view.isFlipped ? 4 : view.bounds.height - 4), in: view)
    }

    @objc private func picked(_ item: NSMenuItem) { pick(item.tag) }
}

private struct MenuAnchorView: NSViewRepresentable {
    var anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

struct Bordered: ViewModifier {
    var radius = 8.0
    var border = Look.line

    func body(content: Content) -> some View {
        content
            .modifier(Lit(radius: radius))
            .background(Look.fill, in: .rect(cornerRadius: radius, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border, lineWidth: 1) }
    }
}

struct Field: View {
    var name: String
    var text: String
    var prompt = ""
    var width: Double?
    var isSelected = false
    /// Return, and when the owner goes elsewhere.
    var onEnd: () -> Void = {}
    /// Escape. Nil: it means nothing to this field.
    var onCancel: (() -> Void)?
    var set: (String) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(name, text: Binding(get: { text }, set: { if $0 != text { set($0) } }), prompt: Text(verbatim: ""))
            .textFieldStyle(.plain)
            .font(.system(size: 13)).foregroundStyle(Look.text)
            .focused($isFocused)
            .onSubmit(onEnd)
            .onExitCommand(perform: onCancel)
            .onChange(of: isFocused) { if !isFocused { onEnd() } }
            // The system draws a prompt in a color of its own.
            .background(alignment: .leading) {
                if text.isEmpty { Line(prompt).foregroundStyle(Color(hex: 0x757575)).accessibilityHidden(true) }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: width ?? .infinity)
            .frame(height: 30)
            .modifier(Bordered(border: isSelected ? Look.text : Look.line))
            .overlay { if isFocused { FocusRing(radius: 8) } }
            .accessibilityLabel(name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct TextButton: View {
    var title: String
    /// Better words for VoiceOver, when the title alone says too little.
    var name: String?
    var icon: SettingsIcon?
    /// Everything it may be called later: it is wide enough for all of that from the beginning.
    var otherTitles: [String] = []
    var isMenu = false
    var action: () -> Void

    init(_ title: String, name: String? = nil, icon: SettingsIcon? = nil, otherTitles: [String] = [], isMenu: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.name = name
        self.icon = icon
        self.otherTitles = otherTitles
        self.isMenu = isMenu
        self.action = action
    }

    var body: some View {
        Press(name: name ?? title, action: action) {
            HStack(spacing: 7) {
                if let icon { SettingsIconView(icon: icon, size: 15) }
                ZStack(alignment: .leading) {
                    ForEach(otherTitles, id: \.self) { Line($0).fixedSize().hidden() }
                    Line(title).fixedSize()
                }
                if isMenu { MenuArrow() }
            }
            .padding(.horizontal, 12).frame(height: 30).modifier(Bordered())
        }
    }
}

struct LinkButton: View {
    var title: String
    var name: String
    var action: () -> Void

    var body: some View {
        Press(name: name, isLink: true, radius: 3, action: action) {
            LinkLabel(title: title)
        }
    }
}

private struct LinkLabel: View {
    var title: String
    @Environment(\.touch) private var touch

    var body: some View {
        let color = switch touch {
        case .none: Look.link
        case .hover: Look.brightLink
        case .down: Color.white
        }
        Line(title).fixedSize().foregroundStyle(color)
            .overlay(alignment: .bottom) { color.frame(height: 1).offset(y: -1) }
    }
}

/// A picture with a name under it.
struct PictureCard<Picture: View>: View {
    var title: String
    var isOn: Bool
    var action: () -> Void
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        Press(name: title, isSelected: isOn, radius: 14, action: action) {
            VStack(alignment: .leading, spacing: 0) {
                picture().frame(maxWidth: .infinity).frame(height: 56).background(.black).padding(.bottom, 8)
                Line(title).padding(.horizontal, 12).padding(.bottom, 9)
            }
            .padding(1)
            .modifier(CardGround(isOn: isOn))
        }
    }
}

struct CardGround: ViewModifier {
    var isOn: Bool
    @Environment(\.touch) private var touch

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        // Not `Lit`: a shape under the picture would round the corners of the picture too.
        content
            .background(.white.opacity(touch.light))
            .background(Look.card)
            .clipShape(shape)
            .overlay { shape.strokeBorder(isOn ? Look.text : .white.opacity(touch.rim), lineWidth: 1) }
    }
}

// MARK: - Page

struct PageTitle: View {
    var title: Phrase
    var note: Phrase
    var lang: Lang

    /// 62 zeros of the design, the widest line that is still easy to read.
    private static let width = 507.7

    /// Broken where browsers break it: the system would rather not leave one word on the last line.
    static func lines(_ note: String) -> String {
        let text = NSAttributedString(string: note, attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let setter = CTTypesetterCreateWithAttributedString(text), source = note as NSString
        var lines: [String] = [], start = 0
        while start < source.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
            lines.append(source.substring(with: NSRange(location: start, length: count)).trimmingCharacters(in: .whitespaces))
            start += count
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Line(Text(title(lang)).tracking(-0.17), size: 17, weight: .semibold, lineHeight: 21.25)
                .accessibilityAddTraits(.isHeader)
            Line(Self.lines(note(lang)), limit: nil).foregroundStyle(Look.dim)
                .accessibilityLabel(note(lang))
                .frame(maxWidth: Self.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3).padding(.bottom, 14)
        }
    }
}

struct Heading: View {
    var title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Line(Text(title).tracking(-0.13), weight: .semibold).padding(.top, 20).padding(.bottom, 7).accessibilityAddTraits(.isHeader)
    }
}

extension ContainerValues {
    /// It only adds to the row above it.
    @Entry var isLowRow = false
}

/// Rows on one card with lines between them.
struct Rows<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { rows in
                ForEach(rows) { row in
                    let isLast = row.id == rows.last?.id
                    row.frame(minHeight: (row.containerValues.isLowRow ? 38 : 44) - (isLast ? 0 : 1)).background(Look.card)
                    // It lies on the card too.
                    if !isLast { Look.line.background(Look.card).frame(height: 1) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: Look.rowRadius, style: .circular))
    }
}

struct Row<Control: View>: View {
    var title: String
    var note: String?
    /// What is wrong with it.
    var warning: String?
    @ViewBuilder var control: () -> Control

    init(_ title: String, note: String? = nil, warning: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.note = note
        self.warning = warning
        self.control = control
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Line(title, limit: nil)
                if let note { Line(note, size: 12, lineHeight: 16.2, limit: nil).foregroundStyle(Look.dim) }
                if let warning { Line(warning, size: 12, lineHeight: 16.2, limit: nil).foregroundStyle(Look.warning) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // What a control says already need not be said twice.
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 12))
    }
}

struct SwitchRow: View {
    var title: String
    var note: String?
    var isOn: Bool
    var set: (Bool) -> Void

    init(_ title: String, note: String? = nil, isOn: Bool, set: @escaping (Bool) -> Void) {
        self.title = title
        self.note = note
        self.isOn = isOn
        self.set = set
    }

    var body: some View { Row(title, note: note) { Switch(name: title, isOn: isOn, set: set) } }
}

/// Cards in as many columns as fit.
struct Cards<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Look.cardWidth), spacing: Look.gap)], spacing: Look.gap, content: content)
    }
}

/// Buttons in a row, and in the next one when there is no more room.
struct Flow: Layout {
    var spacing = 6.0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let places = places(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (view, place) in zip(subviews, places(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func places(_ subviews: Subviews, width: Double) -> [CGRect] {
        var x = 0.0, y = 0.0, height = 0.0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += height + spacing
                height = 0
            }
            defer { x += size.width + spacing }
            height = max(height, size.height)
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// The answer to a button, or why the buttons sleep.
struct NoticeLine: View {
    var text: String?

    var body: some View {
        if let text {
            Line(text, limit: nil).foregroundStyle(Look.warning).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                .textSelection(.enabled)
        }
    }
}
