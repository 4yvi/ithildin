import IthildinKit

/// The colours to choose from for the light of a state. Any other one can be typed.
public enum LightColor: CaseIterable, Sendable {
    case red, coral, orange, yellow, lime, green, teal, ice, blue, violet, pink, white

    public var rgba: RGBA {
        switch self {
        case .red: Palette.red
        case .coral: Palette.coral
        case .orange: Palette.orange
        case .yellow: Palette.yellow
        case .lime: Palette.lime
        case .green: Palette.green
        case .teal: Palette.teal
        case .ice: Palette.ice
        case .blue: Palette.blue
        case .violet: Palette.violet
        case .pink: Palette.pink
        case .white: Palette.white
        }
    }

    /// Below this a thin line on black is hard to make out.
    public static let leastContrast = 3.0
}
