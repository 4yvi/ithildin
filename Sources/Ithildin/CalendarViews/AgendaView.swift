import CalendarCore
import IthildinKit
import NotchCore
import SwiftUI

/// One line under another, with the free time between them.
struct AgendaView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(AgendaRow.rows(context.schedule).enumerated()), id: \.offset) { _, row in
                switch row {
                case .event(let event): line(event)
                case .now(let minute, let next):
                    cells(time: context.texts.clock(minute), color: Ink.red, dot: Ink.red, weight: .medium) {
                        Line(next.map(context.texts.nowNext) ?? Phrase.now(context.lang), weight: .medium).foregroundStyle(Ink.now)
                            .padding(.top, 4).frame(height: 28.15, alignment: .top)
                    }
                case .free(let minutes):
                    cells(time: "", color: .clear, dot: nil) {
                        Line(context.texts.free(for: minutes), size: 12.5, lineHeight: 18.12).foregroundStyle(Ink.faint).padding(.vertical, 1)
                    }
                }
            }
        }
    }

    @ViewBuilder private func line(_ event: DayEvent) -> some View {
        let schedule = context.schedule, isPast = schedule.isPast(event), isSelected = context.isSelected(event)
        let weight: Font.Weight = isSelected ? .semibold : .regular
        cells(
            time: context.texts.clock(event.start), color: isPast ? Ink.past : Ink.time, dot: isPast ? Color(hex: 0x4b4b55) : context.color(event),
            weight: weight
        ) {
            Button { actions.select(event: event.id) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Line(event.title, weight: weight)
                    if schedule.isNow(event), let now = schedule.now {
                        HStack(spacing: 4) {
                            Blocks(progress: schedule.progress(of: event), count: 16, color: context.color(event))
                            Line(context.texts.left(event.end - now)).foregroundStyle(Ink.dim)
                        }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 28.15, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .modifier(HoverGround(color: Color(hex: 0x17171b), radius: 5, spread: 6))
            .foregroundStyle(isPast ? Ink.past : Ink.text)
        }
        if isSelected {
            cells(time: "", color: .clear, dot: nil) {
                EventDetail(event: event, context: context, insets: EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                    .padding(.top, 8).padding(.bottom, 4)
            }
        }
    }

    /// Time, the rail with its dot, and the rest.
    private func cells(
        time: String, color: Color, dot: Color?, weight: Font.Weight = .regular, @ViewBuilder content: () -> some View
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Line(time, weight: weight, lineHeight: 20.15).foregroundStyle(color)
                .padding(.vertical, 4).frame(width: 44, height: time.isEmpty ? 0 : 28.15, alignment: .trailing)
            Color.clear.frame(width: 11)
                .overlay { DashedRail().fill(Color(hex: 0x3b3b45)).frame(width: 1) }
                .overlay(alignment: .topLeading) { if let dot { dot.frame(width: 9, height: 9).at(1, 10) } }
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private struct DashedRail: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for y in stride(from: 0, to: rect.height, by: 6) {
                    path.addRect(CGRect(x: 0, y: y, width: rect.width, height: min(3, rect.height - y)))
                }
            }
        }
    }
}

extension Ink {
    static let now = Color(hex: 0xff7a6f)
}

/// A board of departures.
struct BoardView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        VStack(spacing: 4) {
            ForEach(context.schedule.events) { event in
                let isPast = context.schedule.isPast(event), isNow = context.schedule.isNow(event)
                Button { actions.select(event: event.id) } label: {
                    HStack(spacing: 10) {
                        Line(context.texts.clock(event.start)).frame(width: 52, alignment: .leading)
                        Line(event.title).frame(maxWidth: .infinity, alignment: .leading)
                        Line(context.text.status(event)).fixedSize()
                            .foregroundStyle(isPast ? Ink.past : isNow ? Ink.red : context.color(event))
                    }
                    .foregroundStyle(isPast ? Ink.past : Ink.text)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(HoverGround(color: Color(hex: 0x1c1c22), radius: 6))
                .background(Color(hex: 0x131317), in: .rect(cornerRadius: 6))
                if context.isSelected(event) { EventDetail(event: event, context: context).padding(.bottom, 4) }
            }
        }
    }
}
