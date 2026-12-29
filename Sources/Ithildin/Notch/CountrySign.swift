import CountryCore
import PixelCore

/// Chooses what stands in the menu bar for the country. Knows neither the menu bar nor the time.
struct CountrySign: Equatable {
    enum Face: Equatable {
        case flag(String)
        /// There is no picture of the flag.
        case letters(String)
        /// No connection, or the country is not known yet.
        case blank
    }

    /// One flag becomes another.
    struct Change: Equatable {
        /// Nil for the grey flag: the one before is long gone.
        var old: String?
        var new: String
    }

    private(set) var face = Face.blank
    /// The country is lost and its flag still stands. Somebody has to call `giveUp` in a while.
    private(set) var isWaiting = false
    /// The last known country, also after a lost network.
    private var last: String?

    /// Tells about another country than the last known, when there are pictures for the effect. `canPlay`: the change can be seen and may move.
    mutating func update(_ state: CountryState, canPlay: Bool) -> Change? {
        guard case .known(let code, _, _, _) = state else {
            isWaiting = face != .blank
            return nil
        }
        let before = last, wasBlank = face == .blank
        last = code
        isWaiting = false
        face = Flags.bitmap(code) == nil ? .letters(code) : .flag(code)
        guard canPlay, let before, before != code, wasBlank || Flags.bitmap(before) != nil, Flags.bitmap(code) != nil else { return nil }
        return Change(old: wasBlank ? nil : before, new: code)
    }

    mutating func giveUp() {
        if isWaiting { (face, isWaiting) = (.blank, false) }
    }
}
