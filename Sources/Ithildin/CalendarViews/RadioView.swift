import CalendarCore
import IthildinKit
import NotchCore
import SwiftUI

/// A dial of the day. What stands under the needle is told above it.
struct RadioView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let radio = RadioLayout(context.schedule)
        VStack(spacing: 0) {
            RadioTitle(context: context, radio: radio)
            Strip(width: radio.width + StripModel.panelWidth, height: 96) {
                ZStack(alignment: .topLeading) {
                    TimeScaleMarks().fill(Color(hex: 0x77777f)).frame(width: radio.width, height: 12).at(0, 30)
                    ForEach(radio.hours.marks, id: \.self) { minute in
                        Color(hex: 0xd5d5dc).frame(width: 2, height: 30).at(radio.x(minute) - 1, 22)
                    }
                    HourLabels(hours: radio.hours, size: 12.5, color: Ink.dim, x: radio.x)
                    ForEach(Array(zip(context.schedule.events, radio.stations)), id: \.0.id) { event, span in
                        station(event).frame(width: span.width, height: 26).at(span.x, 60)
                    }
                }
                .at(StripModel.panelWidth / 2, 0)
            }
            .overlay {
                // The panel is black, so a shadow at the ends does for fading out.
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: StripModel.panelWidth * 0.22)
                    Spacer()
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: StripModel.panelWidth * 0.22)
                }
                .padding(.horizontal, -PanelRoot.side).allowsHitTesting(false)
            }
            .overlay {
                Ink.red.frame(width: 2).padding(.top, 20).padding(.bottom, 4)
                    .shadow(color: Ink.red, radius: 5).allowsHitTesting(false)
            }
        }
    }

    private func station(_ event: DayEvent) -> some View {
        let isPast = context.schedule.isPast(event), shape = RoundedRectangle(cornerRadius: 6)
        return Button { actions.select(event: event.id) } label: {
            Line(event.title, size: 12, lineHeight: 17.4)
                .foregroundStyle(isPast ? Ink.time : .black)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(isPast ? Color(hex: 0x3a3a43) : context.color(event), in: shape)
                .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle(radius: 6))
        .ring(context.isSelected(event), shape)
        .compositingGroup().opacity(context.opacity(event))
    }

    private struct TimeScaleMarks: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for x in stride(from: 0, to: rect.width, by: 15) { path.addRect(CGRect(x: x, y: 0, width: 1, height: rect.height)) }
            }
        }
    }
}

private struct RadioTitle: View {
    var context: DayContext
    var radio: RadioLayout
    @Environment(StripModel.self) private var strip

    var body: some View {
        let minute = radio.minute(at: strip.offset), events = context.schedule.events
        let event = events.last { $0.start <= minute && minute < $0.end }, next = events.first { $0.start > minute }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(context.texts.clock(minute)).font(.system(size: 20, weight: .semibold)).tracking(-0.2).fixedSize()
            Text(event?.title ?? next.map { context.texts.free(until: $0.start) } ?? Phrase.free(context.lang))
                .font(.system(size: 13)).lineLimit(1)
                .foregroundStyle(event.map(context.color) ?? Ink.dim)
        }
        .monospacedDigit()
        .offset(y: -1.5)
        .frame(height: 34)
    }
}

extension StripModel {
    /// The usual width of the open panel, the dial is laid out around its middle.
    static let panelWidth = 590.0
}
