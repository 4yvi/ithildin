import CalendarCore
import IthildinKit
import SwiftUI

/// Where a drawing wider than the panel stands. One at a time is enough: there is one day on the screen.
@MainActor @Observable
final class StripModel {
    private(set) var offset = 0.0
    @ObservationIgnored private(set) var viewport = 590.0
    @ObservationIgnored private(set) var content = 590.0
    /// In the panel, for the wheel.
    @ObservationIgnored var frame = CGRect.zero
    /// A drag must not end as a click.
    @ObservationIgnored private(set) var wasDragged = false
    @ObservationIgnored private var key: Key?
    @ObservationIgnored private var dragStart: Double?

    private struct Key: Equatable {
        var style: CalendarStyle
        var day: Int
        var viewport: Double
    }

    /// Goes to "now" for a new drawing or a new day, and to a meeting that has just been chosen.
    func prepare(_ day: PanelState.Day, viewport: Double, reveals: Bool, isAnimated: Bool) {
        guard let metrics = StripMetrics(day.schedule, style: day.style, viewport: viewport) else {
            key = nil
            frame = .zero
            return
        }
        content = metrics.width
        let new = Key(style: day.style, day: day.offset, viewport: viewport)
        if new != key {
            key = new
            self.viewport = viewport
            offset = ScrollRules.start(at: metrics.start, viewport: viewport, content: content, isCentred: metrics.isCentred)
        }
        guard reveals, let span = day.selected.flatMap({ metrics.spans[$0] }),
              let place = ScrollRules.reveal(span, offset: offset, viewport: viewport, content: content, isCentred: metrics.isCentred)
        else { return }
        go(to: place, isAnimated: isAnimated)
    }

    func forget() { key = nil }

    func move(by distance: Double) { offset = ScrollRules.clamp(offset + distance, viewport: viewport, content: content) }

    func go(to place: Double, isAnimated: Bool = true) {
        let place = ScrollRules.clamp(place, viewport: viewport, content: content)
        if isAnimated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) { offset = place }
        } else {
            offset = place
        }
    }

    func drag(by distance: Double) {
        let start = dragStart ?? offset
        dragStart = start
        wasDragged = true
        offset = ScrollRules.clamp(start - distance, viewport: viewport, content: content)
    }

    func endDrag() {
        dragStart = nil
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            wasDragged = false
        }
    }
}

/// The size of a drawing and the places in it. Nil for the ones that fit into the panel.
struct StripMetrics {
    var width, start: Double
    var isCentred = false
    var spans: [String: Span]

    init?(_ day: DaySchedule, style: CalendarStyle, viewport: Double) {
        func all(_ spans: [Span]) -> [String: Span] {
            Dictionary(zip(day.events.map(\.id), spans), uniquingKeysWith: { first, _ in first })
        }
        if day.events.isEmpty { return nil }
        switch style {
        case .list, .board: return nil
        case .road:
            let road = RoadLayout(day)
            (width, start, spans) = (road.width, road.crab ?? 0, all(road.signs.map { Span(x: $0, width: 150) }))
        case .tape:
            let tape = TapeLayout(day)
            (width, start, spans) = (tape.width, tape.scale.start(day), all(day.events.map(tape.block)))
        case .radio:
            let radio = RadioLayout(day)
            (width, spans, isCentred) = (radio.width + viewport, all(radio.stations), true)
            start = radio.x(day.now ?? day.events.first?.start ?? radio.hours.from + 60)
        case .sound:
            let sound = SoundLayout(day)
            (width, start, spans) = (sound.width, sound.scale.start(day), all(day.events.map(sound.hit)))
        case .city:
            let city = CityLayout(day)
            (width, start, spans) = (city.width, city.start, all(city.houses.map(\.span)))
        case .space:
            let space = SpaceLayout(day)
            (width, start) = (space.width, space.scale.start(day))
            spans = all(space.planets.map { Span(x: $0.x - $0.radius, width: $0.radius * 2) })
        }
    }
}

/// A window onto a wide drawing. It is dragged with the mouse, the wheel comes from the panel.
struct Strip<Content: View>: View {
    var width, height: Double
    @ViewBuilder var content: Content
    @Environment(StripModel.self) private var strip

    var body: some View {
        Color.clear
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { content }
                    .frame(width: width, height: height, alignment: .topLeading)
                    .offset(x: -strip.offset)
            }
            .clipped()
            .contentShape(.rect)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4).onChanged { strip.drag(by: $0.translation.width) }.onEnded { _ in strip.endDrag() }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RecordingsScroll.space)) } action: { strip.frame = $0 }
            .padding(.horizontal, -PanelRoot.side)
    }
}

extension View {
    /// Puts the top left corner at a place of the drawing.
    func at(_ x: Double, _ y: Double) -> some View { offset(x: x, y: y) }

    /// The white frame of the chosen meeting, outside of it.
    func ring(_ isOn: Bool, _ shape: some InsettableShape) -> some View {
        overlay { if isOn { shape.inset(by: -1).stroke(.white, lineWidth: 2) } }
    }
}
