import AppKit
import CalendarCore
import NotchCore
import PixelCore
import SwiftUI

/// What the views inside the panel can ask for.
@MainActor @Observable
final class PanelActions {
    @ObservationIgnored var perform: (StateAction) -> Void = { _ in }
    @ObservationIgnored var dismiss: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var selectDay: (Int) -> Void = { _ in }
    @ObservationIgnored var selectEvent: (String) -> Void = { _ in }
    /// Five more recordings, or only the latest ones again.
    @ObservationIgnored var toggleRecordings: () -> Void = {}
    @ObservationIgnored var hint: (HintAction) -> Void = { _ in }
    /// The field of the hints has been clicked.
    @ObservationIgnored var beginTyping: () -> Void = {}

    func select(day: Int) { selectDay(day) }
    func select(event: String) { selectEvent(event) }
}

/// The real panel: SwiftUI views over plain values. Knows which day and which meeting are being looked at, and how many
/// recordings.
@MainActor
final class PanelHost: IslandPanel {
    let view: NSView
    let actions = PanelActions()
    /// The day or the meeting has been changed by a click.
    var onInteraction: () -> Void = {}

    private let model: IslandModel
    /// For pictures: what moves in the panel stands still at this moment.
    private let frozenMs: Double?
    private let hosting: PanelHostingView
    let strip = StripModel()
    private let scroll = PanelScroll()
    let list = RecordingsScroll()
    let voice = PanelVoice()
    let draft = HintDraft()
    /// What the buttons say under the pointer.
    let tips = HoverTips()
    private var state = PanelState()
    private(set) var dayOffset: Int
    private(set) var selected: String?
    private(set) var recordingsShown: Int
    /// The first of the recordings that have just been added. The list goes there as soon as its height is known.
    private var firstAdded: Int?
    private var listHeight = 0.0
    private var shownWidth = 0.0, shownHeight = 0.0
    private var layout = Layout() {
        didSet {
            if layout == oldValue { return }
            model.buttonsMoved()
            tips.contentChanged()
        }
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

    init(
        model: IslandModel, dayOffset: Int = 0, selected: String? = nil, recordingsShown: Int = ContentBuilder.recordingLimit, frozenMs: Double? = nil
    ) {
        self.model = model
        self.frozenMs = frozenMs
        self.dayOffset = dayOffset
        self.selected = selected
        self.recordingsShown = recordingsShown
        if recordingsShown > ContentBuilder.recordingLimit { firstAdded = max(0, recordingsShown - ContentBuilder.recordingStep) }
        hosting = PanelHostingView(rootView: AnyView(EmptyView()))
        let container = PanelContainer(hosting: hosting, strip: strip, scroll: scroll, list: list)
        view = container
        actions.perform = { [weak model] in model?.perform($0) }
        scroll.onMove = { [weak model, tips] in
            model?.buttonsMoved()
            tips.close()
        }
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
        actions.hint = { [weak self, weak model] action in
            self?.onInteraction()
            model?.perform(action)
        }
        actions.beginTyping = { [weak self] in self?.onInteraction() }
        actions.toggleRecordings = { [weak self] in self?.toggleRecordings() }
    }

    private func toggleRecordings() {
        let limit = ContentBuilder.recordingLimit, isLonger = state.hiddenRecordings > 0
        recordingsShown = isLonger ? state.recordings.count + ContentBuilder.recordingStep : limit
        firstAdded = isLonger ? state.recordings.count : 0
        if isAnimated { list.beginSlide(leaving: isLonger ? [] : Array(state.recordings.dropFirst(limit))) }
        onInteraction()
    }

    private var isAnimated: Bool { view.window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The cursor goes into the field of the hints as soon as it is there. While a question is being spoken there is none.
    func beginTyping() {
        if model.shown.hints.hints.phase != .hearing { draft.isWanted = true }
    }

    /// Another of the days at the top of the calendar, by its place among them.
    func moveDay(_ step: (Int) -> Int) {
        guard let tabs = state.day?.tabs, let now = tabs.firstIndex(where: { $0.id == state.day?.offset }) else { return }
        let next = max(0, min(tabs.count - 1, step(now)))
        if next != now { actions.select(day: tabs[next].id) }
    }

    /// A request of Claude is on the screen, down to the button that allows it.
    var showsRequest: Bool {
        guard state.mode != .shut, let place = scroll.request, let item = state.items.first(where: { $0.id == .ask }) else { return false }
        // In a card under something else it has no buttons.
        let hasButtons = item.content.quote != nil && (state.mode == .full || item == state.items.first)
        return hasButtons && place.minY >= 0 && place.maxY <= shownHeight && !tips.covers(place)
    }

    /// Which meeting the panel opens on the next time.
    func look(at event: String?) {
        dayOffset = 0
        selected = event
    }

    func update(_ presentation: Presentation, visible: [StateID]) {
        if presentation.mode != .full && state.mode == .full {
            recordingsShown = ContentBuilder.recordingLimit
            firstAdded = nil
            list.endSlide()
        }
        // Not sooner: the picture stays while it fades away.
        if presentation.mode == .full && state.mode != .full { list.go(to: 0, isAnimated: false) }
        if presentation.mode == .shut && state.mode != .shut {
            // The next time it opens on today again. The picture stays while it fades away.
            dayOffset = 0
            selected = nil
            strip.forget()
            scroll.offset = 0
            draft.panelClosed()
            state.mode = .shut
            layout = Layout()
            tips.isAsleep = true
            return
        }
        if presentation.mode == .shut { return }
        if state.mode == .shut { tips.isAsleep = false }
        let new = model.builder.panel(presentation, visible: visible, dayOffset: dayOffset, selected: selected, recordings: recordingsShown)
        if new == state { return }
        let isNewChoice = new.day?.selected != state.day?.selected
        // Until the height of the panel says something else.
        if new.recordings.count != state.recordings.count { listHeight = Double(new.recordings.count) * RecordingsList.rowHeight }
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
        let content = fitList(limit: limit)
        hosting.contentHeight = content
        scroll.limit = max(0, content - limit)
        scroll.offset = min(scroll.offset, scroll.limit)
        (layout.width, layout.height) = (width, content)
        shownHeight = min(content, limit)
        tips.room = CGSize(width: width, height: shownHeight)
        return shownHeight
    }

    /// The list gives way when the panel is too high. Returns the height of everything.
    private func fitList(limit: Double) -> Double {
        let row = RecordingsList.rowHeight, whole = Double(state.recordings.count) * row
        let rest = hosting.fittingSize.height - listHeight
        let fitted = SizeRules.listHeight(whole: whole, rest: rest, limit: limit, least: Double(ContentBuilder.recordingLimit) * row)
        if fitted != listHeight {
            listHeight = fitted
            render()
        }
        list.fit(whole: whole, height: fitted)
        if let first = firstAdded {
            // Everything is laid out before that, so that nothing but the list moves.
            _ = hosting.fittingSize
            list.go(to: Double(first) * row, isAnimated: isAnimated)
            firstAdded = nil
        }
        return rest + fitted
    }

    func show(_ voice: VoicePicture?) {
        if voice?.frame != self.voice.frame { self.voice.frame = voice?.frame }
    }

    func edgeMoved(to height: Double) { list.edgeMoved(by: height - shownHeight) }

    private func render() {
        if state.mode == .shut || shownWidth == 0 { return }
        hosting.rootView = AnyView(
            ScrolledPanel(content: PanelRoot(state: state, width: shownWidth, listHeight: listHeight))
                .environment(actions).environment(strip).environment(scroll).environment(list).environment(voice).environment(draft).environment(tips)
                .environment(\.displayScale, hosting.pixelsPerPoint).environment(\.frozenMs, frozenMs)
        )
    }
}

/// By itself, so that a word changes one icon and not the whole panel.
@MainActor @Observable
final class PanelVoice {
    /// Of the microphone, see `VoicePicture.frame`. Nil: it stands still, with reduced motion.
    var frame: Int? = VoicePicture.rest.frame
}

/// How far the panel is scrolled when it does not fit on the screen.
@MainActor @Observable
final class PanelScroll {
    var offset = 0.0 {
        didSet { if offset != oldValue { onMove() } }
    }
    @ObservationIgnored var onMove: () -> Void = {}
    @ObservationIgnored var limit = 0.0
    /// Where the button stands that allows what Claude asks for, or where it has stood last.
    @ObservationIgnored var request: CGRect?
}

private struct ScrolledPanel: View {
    var content: PanelRoot
    @Environment(PanelScroll.self) private var scroll
    @Environment(HoverTips.self) private var tips

    var body: some View {
        WholePoints { content }.offset(y: -scroll.offset).overlay(alignment: .topLeading) { HoverTipLayer(tips: tips) }
            .coordinateSpace(.named(RecordingsScroll.space))
    }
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
    private let hosting: PanelHostingView, strip: StripModel, scroll: PanelScroll, list: RecordingsScroll
    /// A gesture that has begun one way goes on this way.
    private var isAlongStrip = false, isAlongList = false

    init(hosting: PanelHostingView, strip: StripModel, scroll: PanelScroll, list: RecordingsScroll) {
        self.hosting = hosting
        self.strip = strip
        self.scroll = scroll
        self.list = list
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
            isAlongList = list.limit > 0 && list.frame.contains(point)
        }
        if isAlongStrip {
            strip.move(by: -(abs(dx) >= abs(dy) ? dx : dy))
            return
        }
        let rest = isAlongList ? list.move(by: -dy) : -dy
        if scroll.limit > 0 && rest != 0 { scroll.offset = max(0, min(scroll.limit, scroll.offset + rest)) }
    }
}
