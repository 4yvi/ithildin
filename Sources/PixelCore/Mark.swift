import Foundation

/// The small signs on the right of the notch.
public enum Mark: String, CaseIterable, Codable, Sendable {
    case spin, tick, ask, bang, eq, dots

    public static let viewBox = ViewBox(0, 0, 31, 31)

    /// `tick` counts from the moment the sign has appeared.
    public func frame(tick f: Int) -> PixelFrame {
        let rects: [PixelRect] = switch self {
        case .spin: Self.dots(Self.spinner[[0, 1, 2, 3, 2, 1][f % 6]])
        case .tick: Self.dots(Array(Self.check.prefix(max(1, min(7, f)))))
        case .ask: Self.dots(Self.question, opacity: f % 6 < 4 ? 1 : 0.35)
        case .bang: f % 6 < 4 ? Self.dots(Self.exclamation) : []
        case .eq: Self.equalizer(f)
        case .dots:
            (0..<3).map {
                PixelRect(Double(2 + $0 * 10), 13, 5, 5, opacity: (f >> 1) % 3 == $0 ? 1 : 0.35)
            }
        }
        return PixelFrame(viewBox: Self.viewBox, rects: rects)
    }

    /// The number of ticks after which the sign repeats itself. The equalizer never does, 64 is long enough.
    public var period: Int { self == .eq ? 64 : self == .tick ? 9 : 6 }

    /// The tick is drawn once and stays.
    public var repeats: Bool { self != .tick }

    private typealias Dot = (Double, Double)

    private static func dots(_ centres: [Dot], opacity: Double = 1) -> [PixelRect] {
        centres.map { PixelRect($0.0 - 2, $0.1 - 2, 4.05, 4.05, opacity: opacity) }
    }

    /// One column of the equalizer by itself, 1…6 high, in the place it has among the others.
    public static func column(_ index: Int, height: Int) -> PixelFrame {
        PixelFrame(viewBox: viewBox, rects: (0..<height).map { PixelRect(Double(1 + index * 6), Double(26 - $0 * 5), 4, 4) })
    }

    /// The one of the mock-up, for a recording that is only drawn. A real one shows `VoicePicture.heights`.
    private static func equalizer(_ f: Int) -> [PixelRect] {
        (0..<5).flatMap { i -> [PixelRect] in
            let wave = 3 * sin(Double(f) * 0.9 + Double(i) * 1.9) + 2 * sin(Double(f) * 0.37 + Double(i))
            let height = 1 + abs((wave + 0.5).rounded(.down))
            return (0..<min(Int(height), 6)).map { PixelRect(Double(1 + i * 6), Double(26 - $0 * 5), 4, 4) }
        }
    }

    private static let check: [Dot] = [(5, 15), (9, 19), (13, 23), (17, 19), (21, 15), (25, 11), (29, 7)]
    private static let question: [Dot] = [
        (7, 7), (7, 11), (11, 3), (15, 3), (15, 19), (15, 27), (19, 3), (19, 15), (23, 7), (23, 11)
    ]
    private static let exclamation: [Dot] = [(15, 3), (15, 7), (15, 11), (15, 15), (15, 19), (15, 27)]
    private static let spinner: [[Dot]] = [
        [(15, 15)],
        [(15, 15), (11, 15), (19, 15), (15, 11), (15, 19)],
        [(15, 15), (11, 11), (19, 19), (11, 19), (19, 11), (15, 7), (15, 23), (7, 15), (23, 15)],
        [
            (15, 15), (11, 15), (19, 15), (15, 11), (15, 19), (7, 7), (23, 23), (7, 23), (23, 7),
            (15, 5), (15, 25), (5, 15), (25, 15)
        ]
    ]
}
