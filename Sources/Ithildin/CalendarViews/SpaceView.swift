import CalendarCore
import IthildinKit
import PixelCore
import SwiftUI

/// A rocket flies from planet to planet.
struct SpaceView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let schedule = context.schedule, space = SpaceLayout(schedule), flown = schedule.now.map(space.scale.x) ?? 0
        Strip(width: space.width, height: SpaceLayout.height) {
            Trail(dots: space.path.filter { $0.x < flown }).fill(Color(hex: 0x6d5a2c)).allowsHitTesting(false)
            Trail(dots: space.path.filter { $0.x >= flown }).fill(Color(hex: 0x4b4b56)).allowsHitTesting(false)
            ForEach(Array(schedule.events.enumerated()), id: \.element.id) { index, event in
                let planet = space.planets[index], alignment: HorizontalAlignment = switch planet.side {
                case .left: .leading
                case .center: .center
                case .right: .trailing
                }
                self.planet(event, planet.radius, index).frame(width: 0, height: 0).at(planet.x, planet.y)
                EventCaption(event: event, context: context, width: planet.label.width, alignment: alignment).at(planet.label.x, 112)
            }
            if schedule.now != nil {
                PixelView(content: .art(.rock, mode: "fly"), size: 30, color: Palette.white)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .at(flown - 15, SpaceLayout.y(flown) - 15)
            }
        }
        .background { Stars() }
    }

    private func planet(_ event: DayEvent, _ radius: Double, _ number: Int) -> some View {
        let isPast = context.schedule.isPast(event)
        return Button { actions.select(event: event.id) } label: {
            Planet(radius: radius, color: isPast ? RGBA(hex: 0x5b5b66) : event.source.rgba, number: number)
                .overlay {
                    if context.schedule.isNow(event) { Blinking(path: { CGPath(ellipseIn: $0, transform: nil) }, color: .white.opacity(0.18)) }
                }
                .contentShape(.circle)
        }
        .buttonStyle(HoverButtonStyle(radius: 200))
        .scaleEffect(context.isSelected(event) ? 1.15 : 1)
        .fixedSize()
        .opacity(context.opacity(event))
        .accessibilityLabel(event.title)
    }

    private struct Trail: Shape {
        var dots: [(x: Double, y: Double)]

        func path(in rect: CGRect) -> Path {
            Path { path in
                for dot in dots { path.addRect(CGRect(x: dot.x, y: dot.y, width: 3, height: 3)) }
            }
        }
    }
}
