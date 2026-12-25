import CalendarCore
import IthildinKit
import SwiftUI

/// A title with the time under it, as in most of the drawings.
struct EventCaption: View {
    var event: DayEvent
    var context: DayContext
    var width: Double
    var alignment = HorizontalAlignment.leading

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Line(Text(event.title).underline(context.isSelected(event)), size: 12.5, weight: .semibold, lineHeight: 16.25)
                .foregroundStyle(context.schedule.isPast(event) ? Ink.past : Ink.text)
            Line(context.text.when(event), size: 12.5, lineHeight: 16.25).foregroundStyle(Ink.dim)
        }
        .frame(width: width, alignment: Alignment(horizontal: alignment, vertical: .top))
        .allowsHitTesting(false)
    }
}

/// The day as a recording: meetings are loud.
struct SoundView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let schedule = context.schedule, sound = SoundLayout(schedule), now = schedule.now ?? 0
        Strip(width: sound.width, height: 140) {
            HourLabels(hours: sound.scale.hours, size: 12, color: Color(hex: 0x77777f), x: sound.scale.x)
            // A shape for each colour is far cheaper than a view for each bar.
            Bars(bars: sound.bars.filter { $0.event == nil && $0.minute < now }).fill(Color(hex: 0x3a3a43))
            Bars(bars: sound.bars.filter { $0.event == nil && $0.minute >= now }).fill(Ink.off)
            ForEach(Array(schedule.events.enumerated()), id: \.element.id) { index, event in
                let bars = sound.bars.filter { $0.event == index }
                Bars(bars: bars.filter { $0.minute < now }).fill(Color(hex: 0x5b5b66))
                Bars(bars: bars.filter { $0.minute >= now }).fill(context.color(event))
                let span = sound.hit(event), shape = RoundedRectangle(cornerRadius: 8)
                Button { actions.select(event: event.id) } label: {
                    shape.fill(.white.opacity(0.001)).contentShape(.rect)
                        .overlay { if context.isSelected(event) { shape.strokeBorder(.white.opacity(0.5), lineWidth: 1) } }
                }
                .buttonStyle(.plain)
                .modifier(HoverGround(color: .white.opacity(13.0 / 255), radius: 8))
                .accessibilityLabel(event.title)
                .frame(width: span.width, height: 76).at(span.x, 22)
                EventCaption(event: event, context: context, width: sound.labels[index]).at(sound.scale.x(event.start), 102)
            }
            if let now = schedule.now { NowLine(minute: now, texts: context.texts, height: 100).at(sound.scale.x(now) - 1, 0) }
        }
    }

    private struct Bars: Shape {
        var bars: [SoundLayout.Bar]

        func path(in rect: CGRect) -> Path {
            Path { path in
                for bar in bars {
                    let radius = min(2.5, bar.height / 2)
                    path.addRoundedRect(
                        in: CGRect(x: bar.x, y: 60 - bar.height / 2, width: 5, height: bar.height),
                        cornerSize: CGSize(width: radius, height: radius)
                    )
                }
            }
        }
    }
}
