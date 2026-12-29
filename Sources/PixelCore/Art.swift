import Foundation
import IthildinKit

/// The icons on the left of the notch.
public enum Art: String, CaseIterable, Codable, Sendable {
    case crab, mic, moff, tel, doc, cal, syn, flag, rock
    /// The microphone while hints are on: what is not filled in it keeps its colour. And their question mark, only for the panel.
    case hmic, hint

    public var viewBox: ViewBox {
        switch self {
        case .crab: ViewBox(0, -10, 66, 66)
        case .mic, .moff, .doc, .hmic: ViewBox(-1, 0, 11, 11)
        case .tel: ViewBox(-1, -1, 13, 13)
        case .cal, .syn: ViewBox(0, 0, 11, 11)
        case .flag: ViewBox(0, 0, 16, 13)
        case .rock: ViewBox(0, 0, 15, 9)
        case .hint: ViewBox(-1.5, -1, 9, 9)
        }
    }

    /// `mode` is what the icon does: "work", "ask", "rec"… For a flag it is the country code, with "~" when it waves.
    /// In the mode "voice" of the microphone the tick is no time but `VoicePicture.frame`.
    public func frame(mode: String, tick: Int) -> PixelFrame {
        let rects = switch self {
        case .crab: Self.crab(mode, tick)
        case .mic: Self.mic(mode, tick, empty: cells(Self.capsule, .fixed(RGBA(hex: 0x6b2a26))))
        case .hmic: Self.mic(mode, tick, empty: cells(Self.capsule).map { PixelRect($0.x, $0.y, $0.w, $0.h, opacity: 0.35) })
        case .hint: cells([".####.", "##..##", "....##", "...##.", "..##..", "......", "..##.."])
        case .moff: Self.mutedMic
        case .tel: Self.phone(tick)
        case .doc: Self.document(mode, tick)
        case .cal: Self.calendar(mode, tick)
        case .syn: Self.arrows(mode, tick)
        case .flag: Self.flag(mode, tick)
        case .rock: Self.rocket(tick)
        }
        return PixelFrame(viewBox: viewBox, rects: rects)
    }

    /// The number of ticks after which the icon repeats itself. 1 for a still one.
    public func period(mode: String) -> Int {
        if mode == "still" { return 1 }
        return switch self {
        case .crab: mode == "err" ? 4 : mode == "done" ? 156 : 52
        case .mic, .hmic: mode == "rec" ? 12 : mode == "voice" ? VoicePicture.frames : 1
        case .moff, .hint: 1
        case .tel: 12
        case .doc: mode == "type" ? 16 : 1
        case .cal, .rock: 6
        case .syn: mode == "run" ? 8 : 1
        case .flag: mode.hasSuffix("~") ? 8 : 1
        }
    }

    // MARK: - Crab

    private static func crab(_ mode: String, _ f: Int) -> [PixelRect] {
        let black = PixelColor.fixed(Palette.black)
        let phase = mode == "still" ? 1 : f % 4
        let step = phase == 0 ? 3.0 : phase == 2 ? -3 : 0
        let arms: Double = switch mode {
        case "ask": f % 4 < 2 ? -20 : -8
        case "done": f % 6 < 3 ? -22 : -10
        default: 0
        }
        let jump = mode == "done" && f % 6 < 3 ? -4.0 : 0
        func part(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: PixelColor = .current) -> PixelRect {
            PixelRect(x, y + jump, w, h, color)
        }
        func eye(_ x: Double) -> [PixelRect] {
            if mode == "err" {
                return [(-2.0, 11.0), (4, 11), (1, 14), (-2, 17), (4, 17)].map { part(x + $0.0, $0.1, 4, 4, black) }
            }
            return [f % 26 == 0 ? part(x, 17, 6, 2.5, black) : part(x, 13, 6, 6.5, black)]
        }
        // The feet stay on the ground while the body jumps.
        let legs = [6.0, 18, 42, 54].enumerated().map { index, x in
            part(x, 39, 6, 13 + (index % 2 != 0 ? -step : step) - jump)
        }
        return [part(0, 13 + arms, 6, 13), part(60, 13 + arms, 6, 13)] + legs + [part(6, 0, 54, 39)] + eye(12) + eye(48)
    }

    // MARK: - Meetings

    private static let capsule = ["...###...", "..#####..", "..#####..", "..#####..", "..#####..", "..#####..", "...###..."]
    private static let stand = ["#.......#", "#.......#", "#.......#", ".#.....#.", "..#####..", "....#....", "..#####.."]

    private static func mic(_ mode: String, _ f: Int, empty: [PixelRect]) -> [PixelRect] {
        if mode == "voice" { return voice(f, empty: empty) }
        guard mode == "rec" else { return cells(stand, y: 4) + cells(capsule) }
        let level = [2, 5, 7, 4, 6, 3][(f / 2) % 6]
        let loud = capsule.enumerated().map { $0 >= 7 - level ? $1 : "" }
        return cells(stand, y: 4) + empty + cells(loud)
    }

    /// Only the inside of the capsule moves. The top of the filling leans to one side and then to the other.
    private static func voice(_ frame: Int, empty: [PixelRect]) -> [PixelRect] {
        let isSilent = frame == 0, (step, crest) = max(0, frame - 1).quotientAndRemainder(dividingBy: VoicePicture.crests)
        let level = isSilent ? 1 : step + 2, top = capsule.count - level
        let filled = capsule.enumerated().map { y, row in
            if y < top { return "" }
            if y > top || isSilent { return row }
            return String(row.enumerated().map { (crest + 2..<crest + 5).contains($0) ? $1 : "." })
        }
        return cells(stand, y: 4) + empty + cells(filled)
    }

    private static let mutedMic: [PixelRect] = cells(stand, y: 4) + cells(capsule) + (0..<9).map {
        PixelRect(Double($0), Double($0 + 1), 1.03, 1.03, .fixed(Palette.red))
    }

    private static func phone(_ f: Int) -> [PixelRect] {
        let handset = [
            ".##........", "####.......", "####.......", ".###.......", "..##.......", "..###......",
            "...###.##..", "....######.", ".....######", "......####.", ".......##.."
        ]
        let shake = f % 12 < 8 ? [0, 1, 0, -1][f % 4] : 0
        return cells(handset, x: shake)
            + (f % 6 < 4 ? cells(["#..", ".#.", "..#"], x: 7, y: 1) : [])
            + (f % 6 < 2 ? cells(["##..", "..#.", "...#", "...#"], x: 8, y: -1) : [])
    }

    private static func document(_ mode: String, _ f: Int) -> [PixelRect] {
        let sheet = ["#######..", "#.....##.", "#.....###"] + Array(repeating: "#.......#", count: 7) + ["#########"]
        let typed = mode == "type" ? f % 16 : 16
        let lines = (0..<3).flatMap { [String(repeating: "#", count: max(0, min(5, typed - $0 * 5))), ""] }
        return cells(sheet) + cells(lines, x: 2, y: 4)
    }

    // MARK: - Calendars

    private static func calendar(_ mode: String, _ f: Int) -> [PixelRect] {
        let sheet = ["..#.....#..", "###########", "###########"] + Array(repeating: "#.........#", count: 6) + ["###########"]
        let day = f % 6 < 3 ? cells(["##", "##"], .fixed(Palette.white), x: mode == "now" ? 3 : 6, y: 6) : []
        return cells(sheet) + cells(["#.#.#", "", "#.#.#"], x: 3, y: 4) + day
    }

    private static func arrows(_ mode: String, _ f: Int) -> [PixelRect] {
        var rects = cells([
            "...####.#..", "..#....##..", ".#....###..", ".#.........", ".#.........", "...........",
            ".........#.", ".........#.", "..###....#.", "..##....#..", "..#.####..."
        ])
        for _ in 0..<(mode == "run" ? (f >> 1) % 4 : 0) {
            rects = rects.map { PixelRect(11 - $0.y - $0.h, $0.x, $0.h, $0.w, $0.color) }
        }
        return rects
    }

    // MARK: - The rest

    /// The wave of a flag: a column hangs a pixel lower or not.
    static func lift(_ x: Int, _ f: Int) -> Double { (sin(Double(x) * 0.7 - Double(f % 8) * 0.785) * 0.5 + 0.5 + 0.5).rounded(.down) }

    private static func flag(_ mode: String, _ f: Int) -> [PixelRect] {
        guard let flag = Flags.bitmap(String(mode.prefix(2))) else { return [] }
        let waves = mode.hasSuffix("~")
        func lift(_ x: Int) -> Double { waves ? Self.lift(x, f) : 0 }
        var rects: [PixelRect] = []
        for y in 0..<FlagBitmap.height {
            var x = 0
            while x < FlagBitmap.width {
                var end = x + 1
                while end < FlagBitmap.width, flag[end, y] == flag[x, y], lift(end) == lift(x) { end += 1 }
                rects.append(PixelRect(
                    Double(x), Double(y) + lift(x), Double(end - x) + 0.03, 1.03, .fixed(flag.palette[flag[x, y]])
                ))
                x = end
            }
        }
        return rects
    }

    private static func rocket(_ f: Int) -> [PixelRect] {
        let hull = ["##.......", "###......", ".#######.", ".########", ".#######.", "###......", "##......."]
        return cells(hull, .fixed(RGBA(hex: 0xe8e8ee)), x: 4, y: 1)
            + cells(["##"], .fixed(Palette.blue), x: 9, y: 4)
            + cells(f % 2 != 0 ? [".#", "##", ".#"] : ["..", ".#", ".."], .fixed(Palette.yellow), x: 2, y: 3)
            + (f % 3 != 0 ? cells(["#"], .fixed(Palette.red), x: 1, y: 4) : [])
    }
}
