import SwiftUI

/// The thin icons of the settings, drawn in a box of 18 by 18.
enum SettingsIcon {
    case gear, notch, spark, calendar, microphone, sync, globe, terminal, sound, folder, copy, tick, question, keyboard

    fileprivate var path: Path {
        switch self {
        case .gear: Self.gearPath
        case .notch: Self.notchPath
        case .spark: Self.sparkPath
        case .calendar: Self.calendarPath
        case .microphone: Self.microphonePath
        case .sync: Self.syncPath
        case .globe: Self.globePath
        case .terminal: Self.terminalPath
        case .sound: Self.soundPath
        case .folder: Self.folderPath
        case .copy: Self.copyPath
        case .tick: Self.tickPath
        case .question: Self.questionPath
        case .keyboard: Self.keyboardPath
        }
    }

    private static let gearPath = Path { path in
        path.addCircle(9, 9, 2.3)
        path.addCircle(9, 9, 5.2)
        for index in 0..<8 {
            let angle = Double(index) * .pi / 4, (x, y) = (cos(angle), sin(angle))
            path.addLine(9 + x * 5.2, 9 + y * 5.2, 9 + x * 7, 9 + y * 7)
        }
    }

    private static let notchPath = Path { path in
        path.addBox(1.8, 3.4, 14.4, 11, radius: 2.2)
        path.move(to: CGPoint(x: 5.8, y: 3.4))
        path.addLine(to: CGPoint(x: 5.8, y: 4.9))
        path.addArc(center: CGPoint(x: 7.3, y: 4.9), radius: 1.5, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        path.addLine(to: CGPoint(x: 10.7, y: 6.4))
        path.addArc(center: CGPoint(x: 10.7, y: 4.9), radius: 1.5, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        path.addLine(to: CGPoint(x: 12.2, y: 3.4))
    }

    private static let sparkPath = Path { path in
        // The top of a star, how far its points reach, and how close to the middle its sides come.
        for (x, y, reach, near, far) in [(7.6, 3.6, 4.8, 0.5, 3.2), (13.6, 11.4, 2.2, 0.2, 1.5)] {
            let middle = CGPoint(x: x, y: y + reach), bend = reach - far, close = reach == 4.8 ? 1.6 : 0.7
            path.move(to: CGPoint(x: x, y: y))
            for quarter in 0..<4 {
                let turn = Double(quarter) * .pi / 2
                func place(_ right: Double, _ up: Double) -> CGPoint {
                    CGPoint(x: middle.x + right * cos(turn) + up * sin(turn), y: middle.y + right * sin(turn) - up * cos(turn))
                }
                path.addCurve(to: place(reach, 0), control1: place(near, bend), control2: place(close, near))
            }
            path.closeSubpath()
        }
    }

    private static let calendarPath = Path { path in
        path.addBox(2.3, 3.4, 13.4, 12, radius: 2.4)
        path.addLine(2.3, 7.2, 15.7, 7.2)
        path.addLine(6, 1.9, 6, 4.7)
        path.addLine(12, 1.9, 12, 4.7)
    }

    private static let microphonePath = Path { path in
        path.addBox(6.6, 1.7, 4.8, 8.8, radius: 2.4)
        path.move(to: CGPoint(x: 3.9, y: 8.3))
        path.addArc(center: CGPoint(x: 9, y: 8.3), radius: 5.1, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        path.addLine(9, 13.4, 9, 16.2)
        path.addLine(6.4, 16.2, 11.6, 16.2)
    }

    private static let syncPath = Path { path in
        path.addTurn(from: CGPoint(x: 3.1, y: 8), to: CGPoint(x: 13.8, y: 5.3), radius: 6)
        path.addTurn(from: CGPoint(x: 14.9, y: 10), to: CGPoint(x: 4.2, y: 12.7), radius: 6)
        path.addLines([CGPoint(x: 14.2, y: 2.4), CGPoint(x: 14.2, y: 5.5), CGPoint(x: 11.1, y: 5.5)])
        path.addLines([CGPoint(x: 3.8, y: 15.6), CGPoint(x: 3.8, y: 12.5), CGPoint(x: 6.9, y: 12.5)])
    }

    private static let globePath = Path { path in
        path.addCircle(9, 9, 6.7)
        path.addEllipse(in: CGRect(x: 6.1, y: 2.3, width: 5.8, height: 13.4))
        path.addLine(2.3, 9, 15.7, 9)
    }

    private static let terminalPath = Path { path in
        path.addBox(1.8, 3, 14.4, 12, radius: 2.4)
        path.addLines([CGPoint(x: 5, y: 7), CGPoint(x: 7.1, y: 9), CGPoint(x: 5, y: 11)])
        path.addLine(9.2, 11.2, 12.8, 11.2)
    }

    private static let soundPath = Path { path in
        path.addLines([
            CGPoint(x: 2.4, y: 6.8), CGPoint(x: 5, y: 6.8), CGPoint(x: 8.8, y: 3.6), CGPoint(x: 8.8, y: 14.4), CGPoint(x: 5, y: 11.2),
            CGPoint(x: 2.4, y: 11.2)
        ])
        path.closeSubpath()
        for radius in [3.2, 6.2] {
            path.addPath(Path { $0.addArc(center: CGPoint(x: 9.2, y: 9), radius: radius, startAngle: .degrees(-42), endAngle: .degrees(42), clockwise: false) })
        }
    }

    private static let folderPath = Path { path in
        path.move(to: CGPoint(x: 2, y: 5.4))
        path.addArc(tangent1End: CGPoint(x: 2, y: 3.6), tangent2End: CGPoint(x: 6.6, y: 3.6), radius: 1.6)
        path.addLine(to: CGPoint(x: 6.6, y: 3.6))
        path.addLine(to: CGPoint(x: 8.4, y: 5.6))
        path.addArc(tangent1End: CGPoint(x: 16, y: 5.6), tangent2End: CGPoint(x: 16, y: 14.6), radius: 1.6)
        path.addArc(tangent1End: CGPoint(x: 16, y: 14.6), tangent2End: CGPoint(x: 2, y: 14.6), radius: 1.6)
        path.addArc(tangent1End: CGPoint(x: 2, y: 14.6), tangent2End: CGPoint(x: 2, y: 5.4), radius: 1.6)
        path.closeSubpath()
    }

    private static let copyPath = Path { path in
        path.addBox(6.2, 6.2, 9.4, 9.4, radius: 2)
        path.addLines([CGPoint(x: 3.6, y: 11.6), CGPoint(x: 2.6, y: 10.6), CGPoint(x: 2.6, y: 4.2), CGPoint(x: 4.2, y: 2.6), CGPoint(x: 10.6, y: 2.6), CGPoint(x: 11.6, y: 3.6)])
    }

    private static let questionPath = Path { path in
        path.addArc(center: CGPoint(x: 9, y: 6.2), radius: 3.4, startAngle: .degrees(180), endAngle: .degrees(59), clockwise: false)
        path.addCurve(to: CGPoint(x: 9, y: 11.8), control1: CGPoint(x: 9.6, y: 9.9), control2: CGPoint(x: 9, y: 10.5))
        path.addLine(9, 15, 9, 15.2)
    }

    private static let keyboardPath = Path { path in
        path.addBox(1.8, 4.4, 14.4, 9.2, radius: 2.2)
        for x in [5.0, 9, 13] { path.addLine(x, 7.6, x + 0.01, 7.6) }
        path.addLine(6, 10.6, 12, 10.6)
    }

    private static let tickPath = Path { $0.addLines([CGPoint(x: 3.4, y: 9.6), CGPoint(x: 7.2, y: 13.2), CGPoint(x: 14.6, y: 5)]) }
}

private extension Path {
    mutating func addCircle(_ x: Double, _ y: Double, _ radius: Double) {
        addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    mutating func addBox(_ x: Double, _ y: Double, _ width: Double, _ height: Double, radius: Double) {
        addRoundedRect(
            in: CGRect(x: x, y: y, width: width, height: height), cornerSize: CGSize(width: radius, height: radius), style: .circular
        )
    }

    mutating func addLine(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        move(to: CGPoint(x: x1, y: y1))
        addLine(to: CGPoint(x: x2, y: y2))
    }

    /// The shorter arc between two points, clockwise.
    mutating func addTurn(from: CGPoint, to: CGPoint, radius: Double) {
        let dx = to.x - from.x, dy = to.y - from.y, chord = hypot(dx, dy)
        let away = (radius * radius - chord * chord / 4).squareRoot()
        let center = CGPoint(x: (from.x + to.x) / 2 - dy / chord * away, y: (from.y + to.y) / 2 + dx / chord * away)
        func angle(_ point: CGPoint) -> Angle { .radians(atan2(point.y - center.y, point.x - center.x)) }
        move(to: from)
        addArc(center: center, radius: radius, startAngle: angle(from), endAngle: angle(to), clockwise: false)
    }
}

struct SettingsIconView: View {
    var icon: SettingsIcon
    var size = 18.0
    var isBright = false
    @Environment(\.touch) private var touch

    var body: some View {
        let scale = size / 18
        icon.path.applying(CGAffineTransform(scaleX: scale, y: scale))
            .stroke(Look.text, style: StrokeStyle(lineWidth: 1.35 * scale, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .opacity(isBright || touch != .none ? 1 : 0.78)
            .accessibilityHidden(true)
    }
}
