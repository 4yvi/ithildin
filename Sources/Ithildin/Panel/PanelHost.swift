import AppKit
import CalendarCore
import NotchCore
import SwiftUI

/// What the views inside the panel can ask for.
@MainActor @Observable
final class PanelActions {
    @ObservationIgnored var perform: (StateAction) -> Void = { _ in }
    @ObservationIgnored var dismiss: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var selectDay: (Int) -> Void = { _ in }
    @ObservationIgnored var selectEvent: (String) -> Void = { _ in }

    func select(day: Int) { selectDay(day) }
    func select(event: String) { selectEvent(event) }
}

/// The real panel: SwiftUI views over plain values. Knows which day and which meeting are being looked at.
@MainActor
final class PanelHost: IslandPanel {
    let view: NSView
    let actions = PanelActions()
    /// The day or the meeting has been changed by a click.
    var onInteraction: () -> Void = {}

    private let model: IslandModel
    private let hosting: PanelHostingView
    let strip = StripModel()
    private let scroll = PanelScroll()
    private var state = PanelState()
    private(set) var dayOffset: Int
    private(set) var selected: String?
    private var shownWidth = 0.0
    private var layout = Layout() {
        didSet { if layout != oldValue { model.buttonsMoved() } }
    }

    /// Everything that decides where the buttons are and what they do, but not the seconds that go by.
    private struct Layout: Equatable {
        struct Item: Equatable {
            var id: StateID
            var buttons: [StateButton]
            var quote: Quote?
            /// Whose words they are.
            var source: String?
        }

        var mode = NotchMode.shut
        var items: [Item] = []
        var width = 0.0, height = 0.0
    }

    init(model: IslandModel, dayOffset: Int = 0, selected: String? = nil) {
        self.model = model
        self.dayOffset = dayOffset
        self.selected = selected
        hosting = PanelHostingView(rootView: AnyView(EmptyView()))
        let container = PanelContainer(hosting: hosting, strip: strip, scroll: scroll)
        view = container
        actions.perform = { [weak model] in model?.perform($0) }
        scroll.onMove = { [weak model] in model?.buttonsMoved() }
        actions.selectDay = { [weak self] day in
            self?.dayOffset = day
            self?.selected = nil
            self?.onInteraction()
        }
        actions.selectEvent = { [weak self] event in
            guard let self, !strip.wasDragged else { return }
            self.selected = self.selected == event ? nil : event
            onInteraction()
        }
    }

    /// Which meeting the panel opens on the next time.
    func look(at event: String?) {
        dayOffset = 0
        selected = event
    }

    func update(_ presentation: Presentation, visible: [StateID]) {
        if presentation.mode == .shut && state.mode != .shut {
            // The next time it opens on today again. The picture stays while it fades away.
            dayOffset = 0
            selected = nil
            strip.forget()
            scroll.offset = 0
            state.mode = .shut
            layout = Layout()
            return
        }
        if presentation.mode == .shut { return }
        let new = model.builder.panel(presentation, visible: visible, dayOffset: dayOffset, selected: selected)
        if new == state { return }
        let isNewChoice = new.day?.selected != state.day?.selected
        state = new
        layout.mode = new.mode
        layout.items = new.items.map { item in
            let content = item.content
            return Layout.Item(id: item.id, buttons: content.buttons, quote: content.quote, source: content.quote.map { _ in content.detail })
        }
        // The first time the width comes a moment later.
        if let day = new.day, shownWidth > 0 {
            strip.prepare(day, viewport: shownWidth, reveals: isNewChoice, isAnimated: view.window != nil)
        }
        render()
    }

    func height(mode: NotchMode, width: Double, limit: Double) -> Double {
        if width != shownWidth {
            shownWidth = width
            if let day = state.day { strip.prepare(day, viewport: width, reveals: day.selected != nil, isAnimated: false) }
            render()
        }
        let content = hosting.fittingSize.height
        hosting.contentHeight = content
        scroll.limit = max(0, content - limit)
        scroll.offset = min(scroll.offset, scroll.limit)
        (layout.width, layout.height) = (width, content)
        return min(content, limit)
    }

    private func render() {
        if state.mode == .shut || shownWidth == 0 { return }
        hosting.rootView = AnyView(
            ScrolledPanel(content: PanelRoot(state: state, width: shownWidth)).environment(actions).environment(strip).environment(scroll)
                .environment(\.displayScale, hosting.pixelsPerPoint)
        )
    }
}

/// How far the panel is scrolled when it does not fit on the screen.
@MainActor @Observable
final class PanelScroll {
    var offset = 0.0 {
        didSet { if offset != oldValue { onMove() } }
    }
    @ObservationIgnored var onMove: () -> Void = {}
    @ObservationIgnored var limit = 0.0
}

private struct ScrolledPanel: View {
    var content: PanelRoot
    @Environment(PanelScroll.self) private var scroll

    var body: some View { WholePoints { content }.offset(y: -scroll.offset) }
}

/// Makes its content as high as the nearest whole point, as browsers do, and keeps it at the top. Otherwise the window
/// would round it up and put the content in the middle, half a point lower.
private struct WholePoints: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: size.width, height: size.height.rounded())
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}

final class PanelHostingView: NSHostingView<AnyView> {
    var contentHeight = 0.0

    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = [.intrinsicContentSize]
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The notch may be larger than on the screen: its letters are drawn for that, not stretched.
    var pixelsPerPoint: Double { window == nil ? 2 : convertToBacking(CGSize(width: 1, height: 1)).width }

    /// SwiftUI draws text for the scale of the screen and does not see that it is magnified after that.
    override func layout() {
        super.layout()
        let scale = pixelsPerPoint
        if let layer, let window, scale != Double(window.backingScaleFactor) { sharpen(layer, scale) }
    }

    private func sharpen(_ layer: CALayer, _ scale: Double) {
        for child in layer.sublayers ?? [] {
            // Only the letters: pictures and plain shapes have nothing to draw again.
            if String(describing: type(of: child)) == "CGDrawingLayer" && child.contentsScale < scale {
                child.contentsScale = scale
                child.setNeedsDisplay()
            }
            sharpen(child, scale)
        }
    }

    /// The first click already counts, even while another program has the keyboard.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Keeps the content at the top while the notch around it changes its size, and turns the wheel into scrolling.
private final class PanelContainer: NSView {
    private let hosting: PanelHostingView, strip: StripModel, scroll: PanelScroll
    /// A gesture that has begun one way goes on this way.
    private var isAlongStrip = false

    init(hosting: PanelHostingView, strip: StripModel, scroll: PanelScroll) {
        self.hosting = hosting
        self.strip = strip
        self.scroll = scroll
        super.init(frame: .zero)
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        hosting.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, hosting.contentHeight))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = hosting.convert(event.locationInWindow, from: nil), isOverStrip = strip.frame.contains(point)
        // A mouse with a plain wheel reports lines.
        let step = event.hasPreciseScrollingDeltas ? 1.0 : 12, dx = event.scrollingDeltaX * step, dy = event.scrollingDeltaY * step
        if event.phase == .began || event.phase == [] && event.momentumPhase == [] {
            isAlongStrip = isOverStrip && (abs(dx) > abs(dy) || scroll.limit == 0)
        }
        if isAlongStrip {
            strip.move(by: -(abs(dx) >= abs(dy) ? dx : dy))
        } else if scroll.limit > 0 {
            scroll.offset = max(0, min(scroll.limit, scroll.offset - dy))
        }
    }
}
