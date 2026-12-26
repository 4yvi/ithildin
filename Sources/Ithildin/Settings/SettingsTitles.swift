import CoreGraphics
import IthildinKit
import LightCore
import NotchCore
import PixelCore

extension BurstEffect {
    private static let titles: [BurstEffect: Phrase] = [
        .rays: .burstRays, .line: .burstLine, .px: .burstPx, .led: .burstLed, .wave: .burstWave, .pulse: .burstPulse,
        .drops: .burstDrops, .eq: .burstEq, .snake: .burstSnake, .bolt: .burstBolt, .echo: .burstEcho, .crabs: .burstCrabs,
        .aurora: .burstAurora, .salute: .burstSalute, .morse: .burstMorse, .check: .burstCheck, .comet: .burstComet, .tide: .burstTide
    ]

    func title(_ lang: Lang) -> String { Self.titles[self].map { $0(lang) } ?? rawValue }
}

extension LightColor {
    func title(_ lang: Lang) -> String {
        let phrase: Phrase = switch self {
        case .red: .colorRed
        case .coral: .colorCoral
        case .orange: .colorOrange
        case .yellow: .colorYellow
        case .lime: .colorLime
        case .green: .colorGreen
        case .teal: .colorTeal
        case .ice: .colorIce
        case .blue: .colorBlue
        case .violet: .colorViolet
        case .pink: .colorPink
        case .white: .colorWhite
        }
        return phrase(lang)
    }
}

extension WorkEffect {
    func title(_ lang: Lang) -> String {
        let phrase: Phrase = switch self {
        case .spark: .workSpark
        case .breath: .workBreath
        case .dash: .workDash
        case .wave: .workWave
        case .dots: .workDots
        case .fill: .workFill
        case .meter: .workMeter
        case .crabs: .workCrabs
        case .still: .workStill
        }
        return phrase(lang)
    }
}

extension HoverEffect {
    func title(_ lang: Lang) -> String {
        let phrase: Phrase = switch self {
        case .grow: .hoverGrow
        case .spring: .hoverSpring
        case .glow: .hoverGlow
        case .follow: .hoverFollow
        case .ripple: .hoverRipple
        case .glint: .hoverGlint
        case .stars: .hoverStars
        case .magnet: .hoverMagnet
        case .meet: .hoverMeet
        case .dashes: .hoverDashes
        case .rainbow: .hoverRainbow
        case .silk: .hoverSilk
        }
        return phrase(lang)
    }
}

extension CalendarStyle {
    func title(_ lang: Lang) -> String {
        let phrase: Phrase = switch self {
        case .list: .calendarList
        case .road: .calendarRoad
        case .board: .calendarBoard
        case .tape: .calendarTape
        case .radio: .calendarRadio
        case .sound: .calendarSound
        case .city: .calendarCity
        case .space: .calendarSpace
        }
        return phrase(lang)
    }
}

/// Flags of 32 by 24 points for a screen of twice the points, with hard edges between their pixels.
@MainActor
enum FlagImages {
    private static var images: [String: CGImage] = [:]

    static func image(_ code: String) -> CGImage? {
        if let image = images[code] { return image }
        guard let flag = Flags.bitmap(code), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = 64, height = 48
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for y in 0..<height {
            for x in 0..<width {
                let color = flag.palette[flag[(2 * x + 1) * FlagBitmap.width / (2 * width), (2 * y + 1) * FlagBitmap.height / (2 * height)]]
                context.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
                context.fill(CGRect(x: x, y: height - 1 - y, width: 1, height: 1))
            }
        }
        images[code] = context.makeImage()
        return images[code]
    }
}
