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
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(hex: value)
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
    public static let coral = RGBA(hex: 0xff8f6b)
    public static let grey = RGBA(hex: 0x8a8a96)
    public static let dim = RGBA(hex: 0xa0a0ab)
    public static let ice = RGBA(hex: 0xbcd9ff)
    public static let white = RGBA(hex: 0xffffff)
    public static let black = RGBA(hex: 0x000000)
}
