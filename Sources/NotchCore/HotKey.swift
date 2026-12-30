/// A key with its modifiers, as Carbon counts them.
public struct HotKey: Codable, Hashable, Sendable {
    public var code: Int
    public var mods: Int

    public init(code: Int, mods: Int) {
        self.code = code
        self.mods = mods
    }

    public static let command = 0x100, shift = 0x200, option = 0x800, control = 0x1000

    /// F1 to F20, by the numbers of the keys.
    public static let functionKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    /// Space, ↩, ⇥, ⌫, ⌦, ⎋, the arrows, ↖, ↘, ⇞ and ⇟.
    private static let withoutLetters: Set = [49, 36, 48, 51, 117, 53, 123, 124, 126, 125, 115, 119, 116, 121]

    /// False when it would take something away from every program: a letter, or a command such as ⌘C. A shortcut needs ⌃ or ⌥.
    /// F1 to F20 do without, and ⌘ is enough for the keys that write nothing. The file of the settings may hold any number.
    public var isPossible: Bool {
        guard (0...0xffff).contains(code), mods & ~(Self.command | Self.shift | Self.option | Self.control) == 0 else { return false }
        return mods & (Self.control | Self.option) != 0 || Self.functionKeys.contains(code)
            || mods & Self.command != 0 && Self.withoutLetters.contains(code)
    }
}
