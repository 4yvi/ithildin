import Foundation
import IthildinKit

/// A flag of 16 by 12 pixels.
public struct FlagBitmap: Equatable, Sendable {
    public static let width = 16, height = 12

    public let palette: [RGBA]
    /// Palette indices, row by row.
    public let pixels: [UInt8]

    public subscript(x: Int, y: Int) -> Int { Int(pixels[y * Self.width + x]) }
}

public enum Flags {
    private static let all: [String: FlagBitmap] = {
        var flags: [String: FlagBitmap] = [:]
        for line in FlagData.text.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 3 else { continue }
            let palette = fields[1].split(separator: ",").compactMap { RGBA(hexString: String($0)) }
            let pixels = fields[2].compactMap { $0.hexDigitValue }.map(UInt8.init)
            guard pixels.count == FlagBitmap.width * FlagBitmap.height, pixels.allSatisfy({ $0 < palette.count })
            else { continue }
            flags[String(fields[0])] = FlagBitmap(palette: palette, pixels: pixels)
        }
        return flags
    }()

    /// Two-letter codes in upper case.
    public static var codes: [String] { all.keys.map { $0.uppercased() }.sorted() }

    public static func bitmap(_ code: String) -> FlagBitmap? { all[code.lowercased()] }

    /// The most visible colours of the flag, at most four. Dark ones are lightened to glow on black.
    public static func lightColors(_ code: String) -> [RGBA] {
        guard let flag = bitmap(code) else { return [Palette.white] }
        let counts = flag.palette.indices.map { index in flag.pixels.count { Int($0) == index } }
        let common = flag.palette.indices.filter { counts[$0] > 8 }
            .sorted { counts[$0] != counts[$1] ? counts[$0] > counts[$1] : $0 < $1 }
        var colors: [RGBA] = []
        for index in common {
            let color = glowing(flag.palette[index])
            if !colors.contains(color) { colors.append(color) }
        }
        return Array(colors.prefix(4))
    }

    private static func glowing(_ color: RGBA) -> RGBA {
        let parts = [color.r, color.g, color.b].map { ($0 * 255).rounded() }
        let high = parts.max() ?? 0, low = parts.min() ?? 0
        if high < 60 || high - low < 25 && high < 150 { return RGBA(hex: 0x8b8b96) }
        if high - low < 25 { return Palette.white }
        let bright = parts.map { $0 * (255 / high) }
        let light = 0.3 * bright[0] + 0.59 * bright[1] + 0.11 * bright[2]
        let lift = light < 120 ? (120 - light) / (255 - light) : 0
        let lifted = bright.map { (($0 + (255 - $0) * lift) + 0.5).rounded(.down) / 255 }
        return RGBA(r: lifted[0], g: lifted[1], b: lifted[2])
    }
}
