import CalendarCore
import IthildinKit
import NotchCore
import SwiftUI

/// The line of the present with the time on it.
struct NowLine: View {
    var minute: Int
    var texts: Formatters
    var height: Double

    var body: some View {
        Ink.red.frame(width: 2, height: height)
            .overlay(alignment: .top) {
                Line(texts.clock(minute), size: 11.5, weight: .semibold, lineHeight: 18).fixedSize()
                    .foregroundStyle(.black).padding(.horizontal, 6).background(Ink.red, in: .rect(cornerRadius: 4))
            }
            .allowsHitTesting(false)
    }
}

/// "9:00" over every hour.
struct HourLabels: View {
    var hours: DayHours
    var size: Double
    var color: Color
    var x: (Int) -> Double

    var body: some View {
        ForEach(hours.marks, id: \.self) { minute in
            Line("\(minute / 60):00", size: size, lineHeight: size * 1.45).foregroundStyle(color)
                .frame(width: 60).at(x(minute) - 30, 0)
        }
    }
}

/// The whole day on a tape, with a small map under it.
struct TapeView: View {
    var context: DayContext
    @Environment(PanelActions.self) private var actions

    var body: some View {
        let schedule = context.schedule, tape = TapeLayout(schedule), scale = tape.scale
        Strip(width: tape.width, height: tape.height) {
            if let now = schedule.now {
                Hatch().stroke(Color(hex: 0x17171b), lineWidth: 4).frame(width: scale.x(now), height: tape.height - 30).clipped().at(0, 22)
            }
            ForEach(scale.hours.marks, id: \.self) { minute in
                Ink.chip.frame(width: 1, height: tape.height - 30).at(scale.x(minute), 22)
            }
            HourLabels(hours: scale.hours, size: 12, color: Color(hex: 0x8f8f9a), x: scale.x)
            ForEach(tape.gaps, id: \.span.x) { gap in
                Line(context.texts.free(for: gap.minutes), size: 12.5, lineHeight: 18.12).foregroundStyle(Ink.faint)
                    .frame(width: gap.span.width).at(gap.span.x, 44)
            }
            ForEach(Array(zip(schedule.events, tape.lanes)), id: \.0.id) { event, lane in
                let span = tape.block(event)
                block(event).frame(width: span.width, height: 50).at(span.x, tape.top(lane: lane))
                if context.isSelected(event) {
                    context.color(event).frame(width: 2, height: max(0, tape.height - tape.top(lane: lane) - 52))
                        .at(span.x + 18, tape.top(lane: lane) + 52)
                }
            }
            if let now = schedule.now { NowLine(minute: now, texts: context.texts, height: tape.height - 8).at(scale.x(now) - 1, 0) }
        }
        .overlay {
            // The panel is black, so a shadow at the ends does for fading out.
            HStack {
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                Spacer()
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 26)
            }
            .padding(.horizontal, -PanelRoot.side).allowsHitTesting(false)
        }
        DayMap(context: context, tape: tape).padding(.top, 4).padding(.bottom, 2)
        if let event = context.selected {
            EventDetail(event: event, context: context).padding(.top, 6)
        } else {
            Line(Phrase.tapeHint(context.lang), limit: 2).foregroundStyle(Ink.dim).padding(.top, 6)
        }
    }

    private func block(_ event: DayEvent) -> some View {
        let isPast = context.schedule.isPast(event), shape = RoundedRectangle(cornerRadius: 7)
        return Button { actions.select(event: event.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                // The system drops a space before the dots, unless something follows it: here a joiner without a width.
                Line(event.title.replacing(" ", with: " \u{2060}"), weight: .semibold, lineHeight: 16.9)
                Line(context.text.block(event), size: 12, lineHeight: 15.6).opacity(0.8)
            }
            .foregroundStyle(isPast ? Color(hex: 0xc4c4cc) : .black)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(isPast ? Color(hex: 0x34343c) : context.color(event))
            .clipShape(shape)
            .contentShape(.rect)
        }
        .buttonStyle(HoverButtonStyle(radius: 7))
        .ring(context.isSelected(event), shape)
        .compositingGroup().opacity(context.opacity(event))
    }

    private struct Hatch: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                let step = 8 * 2.0.squareRoot()
                for x in stride(from: -rect.height, to: rect.width + rect.height, by: step) {
                    path.move(to: CGPoint(x: x, y: rect.height))
                    path.addLine(to: CGPoint(x: x + rect.height, y: 0))
                }
            }
        }
    }
}

/// The whole day in one line. The light window is what the tape shows, a click or a drag moves it.
private struct DayMap: View {
    var context: DayContext
    var tape: TapeLayout
    @Environment(StripModel.self) private var strip

    var body: some View {
        GeometryReader { box in
            let unit = box.size.width / tape.width
            ZStack(alignment: .topLeading) {
                Color(hex: 0x121215)
                ForEach(context.schedule.events) { event in
                    let span = tape.scale.span(event)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(context.schedule.isPast(event) ? Color(hex: 0x5b5b66) : context.color(event))
                        .frame(width: max(2, span.width * unit), height: 8).at(span.x * unit, 7)
                }
                if let now = context.schedule.now { Ink.red.frame(width: 2).at(tape.scale.x(now) * unit, 0) }
                RoundedRectangle(cornerRadius: 5).fill(.white.opacity(20.0 / 255))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color(hex: 0x8a8a95), lineWidth: 1) }
                    .frame(width: strip.viewport * unit).at(strip.offset * unit, 0)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let place = value.location.x / unit - strip.viewport / 2
                strip.go(to: place, isAnimated: abs(value.translation.width) < 1)
            })
        }
        .frame(height: 22)
        .modifier(HoverLight(radius: 5))
        .clipShape(.rect(cornerRadius: 5))
        .accessibilityElement()
        .accessibilityLabel(Phrase.wholeDay(context.lang))
    }
}
