import CalendarCore
import IthildinKit
import PixelCore
import SwiftUI

/// A crab walks through the day past signposts.
struct RoadView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let schedule = context.schedule, road = RoadLayout(schedule)
        Strip(width: road.width, height: RoadLayout.height) {
            Ground().frame(width: road.width).at(0, RoadLayout.height - 16)
            ForEach(Array(zip(schedule.events, road.signs)), id: \.0.id) { event, x in
                sign(event).at(x, RoadLayout.height - 16 - 98)
            }
            if let crab = road.crab {
                PixelView(content: .art(.crab, mode: "work"), size: 34, color: Palette.claude)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .at(crab - 17, RoadLayout.height - 16 - 34)
            }
        }
        .background { Stars() }
    }

    private func sign(_ event: DayEvent) -> some View {
        let isPast = context.schedule.isPast(event)
        let shape = UnevenRoundedRectangle(bottomTrailingRadius: 5, topTrailingRadius: 5)
        return Button { actions.select(event: event.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                // A name that does not fit takes all of the width, not only what is left of it.
                ViewThatFits(in: .horizontal) {
                    Line(event.title, weight: .semibold).fixedSize()
                    Line(event.title, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(isPast ? Ink.time : .black)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(isPast ? Color(hex: 0x3a3a43) : context.color(event), in: shape)
                .ring(context.isSelected(event), shape)
                .frame(maxWidth: 148, alignment: .leading)
                Line(context.text.when(event), size: 12.5, lineHeight: 18.12).foregroundStyle(isPast ? Ink.past : Ink.time)
                    .padding(.top, 4).padding(.leading, 9)
                Spacer(minLength: 0)
            }
            .padding(.leading, 2)
            .frame(width: 150, height: 98, alignment: .topLeading)
            .background(alignment: .leading) { Color(Palette.grey).frame(width: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle(radius: 5))
        .compositingGroup().opacity(context.opacity(event))
    }
}
