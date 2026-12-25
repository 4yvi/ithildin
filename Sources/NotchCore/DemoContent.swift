import PixelCore

/// Made-up values for `--demo` and the pictures.
public enum DemoContent {
    public static func content(of id: StateID, among active: [StateID], country: String = "NL") -> StateContent {
        let isAlone = active.count < 2
        return switch id {
        case .idle: StateContent()
        case .work: StateContent(mark: .spin, progress: 4.0 / 7)
        case .ask, .offer, .stop: StateContent(mark: .ask)
        case .done, .ready: StateContent(mark: .tick)
        case .err: StateContent(mark: .bang)
        case .soon: StateContent(text: isAlone ? "12 min" : "8 min")
        case .last: StateContent(text: "0:59", isBold: true)
        case .rec: StateContent(text: isAlone ? "12:34" : "17:14", isBold: true, mark: .eq, markIsForMain: true)
        case .call: StateContent(text: "25 min")
        case .also: StateContent(text: "now")
        case .trans: StateContent(text: "64%", progress: 0.64)
        case .sync: StateContent(mark: .dots, progress: 0.4)
        case .synced: StateContent(text: "+3")
        case .flag: StateContent(text: country, artMode: country + "~", lightColors: Flags.lightColors(country))
        }
    }
}
