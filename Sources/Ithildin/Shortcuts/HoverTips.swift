import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// What the pointer finds out about a button.
struct HoverTip: Equatable {
    var title: String
    /// Nil only for a button that has no words of its own.
    var key: HotKey?
}

/// The small plate beside the button under the pointer. The one of the system does not come in the notch, and here nothing
/// has to be waited for.
@MainActor @Observable
final class HoverTips {
    struct Shown: Equatable {
        var id: UUID
        var tip: HoverTip
        var button: CGRect
        /// What it should not lie upon.
        var others: [CGRect]
        /// The part of the panel that is seen.
        var room: CGSize
    }

    static let delay = Duration.milliseconds(300)
    /// On the way to the next button it does not wait again.
    static let warmth = Duration.milliseconds(300)

    private(set) var shown: Shown?
    @ObservationIgnored var room = CGSize.zero
    /// While the panel fades away the pointer may still come to its buttons.
    @ObservationIgnored var isAsleep = false { didSet { close() } }
    @ObservationIgnored var isStill: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Where the plate lies. Nil without one.
    @ObservationIgnored var frame: CGRect?
    @ObservationIgnored private var places: [UUID: CGRect] = [:]
    @ObservationIgnored private var tips: [UUID: HoverTip] = [:]
    /// The button under the pointer. Nil too after a click or when it has moved away: then the pointer has to come anew.
    @ObservationIgnored private var over: UUID?
    @ObservationIgnored private var left: ContinuousClock.Instant?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    // MARK: - The pointer

    func entered(_ id: UUID) {
        if isAsleep { return }
        over = id
        let isWarm = shown != nil || left.map { .now - $0 < Self.warmth } == true
        hide()
        begin(after: isWarm ? nil : Self.delay)
    }

    func exited(_ id: UUID) {
        // The next button may have been told first.
        if over != id { return }
        over = nil
        if shown != nil { left = .now }
        hide()
    }

    private func begin(after delay: Duration?) {
        waiting?.cancel()
        waiting = nil
        guard let delay else { return show(isCold: false) }
        if over.flatMap({ tips[$0] }) == nil { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.show(isCold: true) }
        }
    }

    private func show(isCold: Bool) {
        guard let over, let tip = tips[over], let button = places[over] else { return }
        let new = Shown(id: over, tip: tip, button: button, others: places.filter { $0.key != over }.map(\.value), room: room)
        if isCold && !isStill() { withAnimation(.easeOut(duration: 0.12)) { shown = new } } else { shown = new }
        left = nil
    }

    private func hide() {
        waiting?.cancel()
        waiting = nil
        frame = nil
        if shown != nil { shown = nil }
    }

    /// A press, the wheel, or the panel has closed.
    func close() {
        (over, left) = (nil, nil)
        hide()
    }

    /// Other buttons or other words. The pointer may still be over the same one.
    func contentChanged() {
        if over == nil { return }
        left = nil
        hide()
        begin(after: Self.delay)
    }

    // MARK: - The buttons

    /// Something that is there, a button or what has to be read. When what is under the pointer moves away, its plate goes.
    func place(_ id: UUID, _ frame: CGRect) {
        let old = places.updateValue(frame, forKey: id)
        if old != nil && old != frame && over == id { close() }
    }

    func set(_ id: UUID, _ tip: HoverTip?) {
        if tips[id] == tip { return }
        tips[id] = tip
        if over == id { contentChanged() }
    }

    func gone(_ id: UUID) {
        (places[id], tips[id]) = (nil, nil)
        if over == id { close() }
    }

    /// Nobody can see what is under it.
    func covers(_ place: CGRect) -> Bool { frame.map { $0.intersects(place) } == true }

    // MARK: - Its place

    /// Under the button, else over it, else beside it: the first place with room that hides the least of the others. Never
    /// beyond the edge.
    nonisolated static func frame(_ size: CGSize, for button: CGRect, others: [CGRect], room: CGSize) -> CGRect {
        let gap = 4.0, margin = 6.0
        let width = min(size.width, room.width - 2 * margin), x = max(margin, min(room.width - margin - width, button.midX - width / 2))
        let y = max(margin, min(room.height - margin - size.height, button.midY - size.height / 2))
        func at(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x, y: y, width: width, height: size.height) }
        let under = at(x, button.maxY + gap), over = at(x, button.minY - gap - size.height)
        // The light of a button without a ground reaches beyond it.
        let sides = [at(button.minX - 3 * gap - width, y), at(button.maxX + 3 * gap, y)]
        let inside = CGRect(origin: .zero, size: room).insetBy(dx: margin, dy: 0)
        func hidden(_ place: CGRect) -> Double {
            others.reduce(0) { sum, other in
                let common = place.intersection(other)
                return common.isNull ? sum : sum + common.width * common.height
            }
        }
        let places = [under, over] + sides
        return places.filter { $0.minY >= 2 && $0.maxY <= room.height - margin && $0.minX >= inside.minX && $0.maxX <= inside.maxX }
            .enumerated().min { (hidden($0.element), $0.offset) < (hidden($1.element), $1.offset) }?.element ?? at(x, y)
    }
}

// MARK: - In SwiftUI

/// Draws the plate over the panel. It takes no room and no clicks.
struct HoverTipLayer: View {
    var tips: HoverTips

    var body: some View {
        // As large as nothing at all: the plate finds its place by itself.
        Color.clear.frame(width: 0, height: 0)
            .overlay(alignment: .topLeading) {
                if let shown = tips.shown {
                    Placed(shown: shown) {
                        Plate(tip: shown.tip)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { tips.frame = $0 }
                    }
                    .frame(width: shown.room.width, height: shown.room.height)
                    .fixedSize()
                    .id(shown.id)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(.named(Self.space))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private nonisolated static let space = "tips"

    private struct Placed: Layout {
        var shown: HoverTips.Shown

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { shown.room }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let plate = subviews.first else { return }
            let place = HoverTips.frame(plate.sizeThatFits(.unspecified), for: shown.button, others: shown.others, room: shown.room)
            plate.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private struct Plate: View {
        var tip: HoverTip

        var body: some View {
            HStack(spacing: 8) {
                Line(tip.title, size: 12, lineHeight: 18).foregroundStyle(Ink.text)
                if let key = tip.key {
                    Line(key.title, size: 12, weight: .medium, lineHeight: 18).fixedSize().foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .background(.white.opacity(0.13), in: .rect(cornerRadius: 5))
                }
            }
            .padding(.leading, 9).padding(.trailing, tip.key == nil ? 9 : 4).padding(.vertical, 4)
            .background(Color(hex: 0x2b2b33), in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
            .shadow(color: .black.opacity(0.6), radius: 5, y: 2)
        }
    }
}

extension View {
    /// What the shortcut of a button does, with its keys, once the pointer rests on it. Without keys there is nothing to say,
    /// unless the button is only an icon.
    func tip(of action: ShortcutAction?, _ title: String? = nil, isIcon: Bool = false) -> some View {
        modifier(ButtonTip { tips in
            let key = action.flatMap { tips.keys[$0] }
            guard key != nil || isIcon, let title = title ?? action?.title(tips.lang) else { return nil }
            return HoverTip(title: title, key: key)
        })
    }

    /// `title`: what stands on the button.
    func tip(button action: StateAction, _ title: String) -> some View {
        modifier(ButtonTip { tips in
            guard let shortcut = tips.shortcut(of: action), let key = tips.keys[shortcut] else { return nil }
            // It starts and stops, the button does one of the two.
            return HoverTip(title: shortcut == .record ? title : shortcut.title(tips.lang), key: key)
        })
    }

    /// The plates of the buttons should not lie upon it.
    func keptClearOfTips() -> some View { modifier(TipPlace()) }
}

private struct ButtonTip: ViewModifier {
    var tip: (ShortcutTips) -> HoverTip?
    @Environment(\.shortcutTips) private var shortcuts
    @Environment(HoverTips.self) private var tips: HoverTips?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let tip = tip(shortcuts)
        content
            .onHover { if $0 { tips?.entered(id) } else { tips?.exited(id) } }
            .onChange(of: tip, initial: true) { tips?.set(id, tip) }
            .onAppear { tips?.set(id, tip) }
            .modifier(TipPlace(id: id))
            .accessibilityHint(tip?.key?.spoken(shortcuts.lang) ?? "")
    }
}

private struct TipPlace: ViewModifier {
    @Environment(HoverTips.self) private var tips: HoverTips?
    @State private var own = UUID()
    @State private var last = Last()
    var id: UUID?

    /// The panel may get another window, with the lid for one. Then everything goes and comes again in the same place, and
    /// nobody tells of a change.
    private final class Last { var frame: CGRect? }

    init(id: UUID? = nil) { self.id = id }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RecordingsScroll.space)) } action: {
                last.frame = $0
                tips?.place(id ?? own, $0)
            }
            .onAppear { if let frame = last.frame { tips?.place(id ?? own, frame) } }
            .onDisappear { tips?.gone(id ?? own) }
    }
}

// MARK: - The light under the pointer

/// Everything that can be pressed becomes lighter under the pointer, and once more when it is pressed. Nothing moves.
struct HoverLight: ViewModifier {
    var radius: Double
    /// How far it reaches beyond a button without a ground of its own.
    var spread = 0.0
    var isPressed = false
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isHovering || isPressed {
                    RoundedRectangle(cornerRadius: radius).fill(.white.opacity(isPressed ? 0.22 : 0.12)).padding(.horizontal, -spread).allowsHitTesting(false)
                }
            }
            .onHover { isHovering = $0 }
    }
}

struct HoverButtonStyle: ButtonStyle {
    var radius: Double
    var spread = 0.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(HoverLight(radius: radius, spread: spread, isPressed: configuration.isPressed))
    }
}
