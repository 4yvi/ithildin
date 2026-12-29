import Foundation

/// An sRGB colour with components from 0 to 1.
public struct RGBA: Hashable, Sendable, Codable {
    public var r, g, b, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// `part` of the way to the other colour.
    public func mixed(with other: RGBA, _ part: Double) -> RGBA {
        RGBA(r: r + (other.r - r) * part, g: g + (other.g - g) * part, b: b + (other.b - b) * part, a: a + (other.a - a) * part)
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            r: Double((hex >> 16) & 0xff) / 255,
            g: Double((hex >> 8) & 0xff) / 255,
            b: Double(hex & 0xff) / 255,
            a: alpha
        )
    }

    /// "d97857", "#d97857" or "#fff".
    public init?(hexString: String) {
        var digits = hexString.hasPrefix("#") ? String(hexString.dropFirst()) : hexString
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(hex: value)
    }

    /// "#d97857"
    public var hexString: String {
        "#" + [r, g, b].map { part in
            let digits = String(Int((max(0, min(1, part)) * 255).rounded()), radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    /// From 1, black itself, to 21 for white, as WCAG counts it.
    public var contrastWithBlack: Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return (0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) + 0.05) / 0.05
    }
}

/// The colours of the parts of the app.
public enum Palette {
    public static let claude = RGBA(hex: 0xd97857)
    public static let green = RGBA(hex: 0x4cd98a)
    public static let red = RGBA(hex: 0xff5a4d)
    public static let blue = RGBA(hex: 0x5aaaff)
    public static let teal = RGBA(hex: 0x35c9a5)
    public static let yellow = RGBA(hex: 0xffc14d)
    /// The hints: brighter than that of a question.
    public static let hint = RGBA(hex: 0xffd23f)
    public static let coral = RGBA(hex: 0xff8f6b)
    public static let orange = RGBA(hex: 0xff9d2e)
    public static let lime = RGBA(hex: 0xc3e64e)
    public static let violet = RGBA(hex: 0xa584ff)
    public static let pink = RGBA(hex: 0xff7ac8)
    public static let grey = RGBA(hex: 0x8a8a96)
    /// A block that is not lit.
    public static let off = RGBA(hex: 0x2a2a31)
    public static let dim = RGBA(hex: 0xa0a0ab)
    public static let ice = RGBA(hex: 0xbcd9ff)
    public static let white = RGBA(hex: 0xffffff)
    public static let black = RGBA(hex: 0x000000)
}
