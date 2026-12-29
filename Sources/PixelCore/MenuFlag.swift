import IthildinKit

/// The flag of the notch as it stands in the menu bar, a point for a pixel. Or a grey one, when there is no country.
public struct MenuFlag: Equatable, Sendable {
    /// The side of a pixel in points.
    public static let unit = 1.0
    /// The box the icon is laid out in, like all others a square.
    public static let box = Double(FlagBitmap.width) * unit
    /// The grey flag stands still on this step of the wave.
    static let stillTick = 1

    /// Nil for the grey one.
    let code: String?
    /// Row by row.
    let colors: [RGBA]

    /// Nil when there is no picture of this flag.
    public init?(_ code: String) {
        guard let flag = Flags.bitmap(code) else { return nil }
        self.code = code
        colors = flag.pixels.map { Self.visible(flag.palette[Int($0)]) }
    }

    public init(grey: RGBA) {
        code = nil
        colors = Array(repeating: grey, count: FlagBitmap.width * FlagBitmap.height)
    }

    /// Black would be a hole in a dark menu bar.
    private static func visible(_ color: RGBA) -> RGBA { max(color.r, color.g, color.b) < 0.2 ? RGBA(hex: 0x3a3a42) : color }

    /// How far a column hangs down.
    func lift(_ x: Int, _ tick: Int) -> Double { Art.lift(x, code == nil ? Self.stillTick : tick) }

    /// The same frame as in the notch, but for black.
    public func frame(tick: Int) -> PixelFrame {
        guard let code else {
            return PixelFrame(viewBox: Art.flag.viewBox, rects: colors.enumerated().map { index, color in
                let (y, x) = index.quotientAndRemainder(dividingBy: FlagBitmap.width)
                return PixelRect(Double(x), Double(y) + lift(x, tick), 1, 1, .fixed(color))
            })
        }
        var frame = Art.flag.frame(mode: code + "~", tick: tick)
        for index in frame.rects.indices {
            if case .fixed(let color) = frame.rects[index].color { frame.rects[index].color = .fixed(Self.visible(color)) }
        }
        return frame
    }

    /// The step of the wave at a time in seconds. All icons step together.
    public static func tick(at time: Double) -> Int { Int(time * 1000 / PixelClock.tickMs) % Art.flag.period(mode: "~") }
}
