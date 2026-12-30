import CalendarCore
import IthildinKit
import PixelCore
import SwiftUI

/// Every meeting is a house, the one that goes on has its lights on.
struct CityView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions
    nonisolated private static let street = CityLayout.height - 52

    var body: some View {
        let schedule = context.schedule, city = CityLayout(schedule)
        Strip(width: city.width, height: CityLayout.height) {
            Backdrop(houses: city.backdrop).fill(Color(hex: 0x17171c)).allowsHitTesting(false)
            ForEach(Array(schedule.events.enumerated()), id: \.element.id) { index, event in
                let house = city.houses[index]
                self.house(event).frame(width: house.span.width, height: house.height).at(house.span.x, Self.street - house.height)
                EventCaption(event: event, context: context, width: city.labels[index]).at(house.span.x, CityLayout.height - 32.5)
            }
            Ground().frame(width: city.width).at(0, CityLayout.height - 34 - 16)
            if let crab = city.crab {
                PixelView(content: .art(.crab, mode: "work"), size: 22, color: Palette.claude)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .at(crab - 11, CityLayout.height - 50 - 22)
            }
        }
        .background { Stars() }
    }

    private func house(_ event: DayEvent) -> some View {
        let isPast = context.schedule.isPast(event), isDim = context.selected != nil && !context.isSelected(event)
        // While one is chosen the others go dark, but not transparent: there are houses behind them.
        func shade(_ color: RGBA, _ strength: Double) -> Color {
            let k = strength * (isDim ? 0.5 : 1)
            return Color(RGBA(r: color.r * k, g: color.g * k, b: color.b * k))
        }
        let wall = isPast ? shade(RGBA(hex: 0x2c2c34), 1) : shade(event.source.rgba, 0.62)
        let light = isPast ? shade(RGBA(hex: 0x3d3d47), 1) : shade(RGBA(hex: 0xffe2a0), 1)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
        return Button { actions.select(event: event.id) } label: {
            shape.fill(wall)
                .overlay { Windows().fill(light) }
                .overlay { if context.schedule.isNow(event) { Blinking(path: { Windows().path(in: $0).cgPath }, color: .white) } }
                .overlay(alignment: .top) { wall.frame(width: 2, height: 9).offset(y: -9) }
                .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle(radius: 3))
        .ring(context.isSelected(event), shape)
        .accessibilityLabel(event.title)
    }

    private struct Windows: Shape {
        func path(in rect: CGRect) -> Path {
            let box = CGRect(x: 6, y: 7, width: max(0, rect.width - 12), height: max(0, rect.height - 7))
            return Path { path in
                for y in stride(from: 0, to: box.height, by: 13) {
                    for x in stride(from: 0, to: box.width, by: 11) {
                        path.addRect(CGRect(
                            x: box.minX + x, y: box.minY + y, width: min(5, box.width - x), height: min(6, box.height - y)
                        ))
                    }
                }
            }
        }
    }

    private struct Backdrop: Shape {
        var houses: [CityLayout.House]

        func path(in rect: CGRect) -> Path {
            Path { path in
                for house in houses {
                    path.addRect(CGRect(x: house.span.x, y: CityView.street - house.height, width: house.span.width, height: house.height))
                }
            }
        }
    }
}
