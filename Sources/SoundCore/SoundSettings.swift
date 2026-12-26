import Foundation

/// What may be heard.
public enum SoundAction: String, CaseIterable, Codable, Sendable {
    case ask, done, error, soon, last, begun, offer, recording = "rec", ready, country

    /// The sound it has until the owner chooses another one.
    public var usualSound: SoundID {
        switch self {
        case .ask: .ask
        case .done: .rise
        case .error: .low
        case .soon: .bell
        case .last: .echo
        case .begun: .chord
        case .offer: .knock
        case .recording: .drop
        case .ready: .spark
        case .country: .turn
        }
    }
}

/// The page of the sounds. Like all the settings it is read without failing: what is missing or unknown becomes usual.
public struct SoundSettings: Codable, Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        public var isOn = true
        public var sound: SoundID
        /// Nil: the same as everything else.
        public var theme: SoundTheme?

        public init(_ sound: SoundID, _ theme: SoundTheme? = nil, isOn: Bool = true) {
            (self.sound, self.theme, self.isOn) = (sound, theme, isOn)
        }
    }

    public var isOn = true
    public var theme = SoundTheme.wood
    /// Percent.
    public var volume = 50.0
    private var choices: [SoundAction: Choice]

    public static let volumeRange = 5.0...100

    public init() { choices = Dictionary(uniqueKeysWithValues: SoundAction.allCases.map { ($0, Choice($0.usualSound)) }) }

    public subscript(action: SoundAction) -> Choice {
        get { choices[action] ?? Choice(action.usualSound) }
        set { choices[action] = newValue }
    }

    public func pick(_ action: SoundAction) -> SoundPick { SoundPick(self[action].sound, self[action].theme ?? theme) }

    public func isHeard(_ action: SoundAction) -> Bool { isOn && self[action].isOn }

    /// The volume as a player wants it. Half of the way is much quieter than half of the numbers.
    public var level: Double { pow(volume / 100, 1.5) }

    /// Another sound for every action, no two alike. Nothing else changes.
    public mutating func shuffle() {
        for (action, sound) in zip(SoundAction.allCases, SoundID.allCases.shuffled()) { self[action].sound = sound }
    }

    // MARK: - Coding

    private enum Key: String, CodingKey { case isOn = "on", theme, volume = "vol", actions = "acts" }
    private enum ChoiceKey: String, CodingKey { case isOn = "on", sound, theme }

    /// The names of the actions are the keys, those of another version are passed over.
    private struct ActionKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ action: SoundAction) { stringValue = action.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        guard let box = try? decoder.container(keyedBy: Key.self) else { return }
        if let found = try? box.decode(Bool.self, forKey: .isOn) { isOn = found }
        if let found = try? box.decode(SoundTheme.self, forKey: .theme) { theme = found }
        if let found = try? box.decode(Double.self, forKey: .volume), Self.volumeRange.contains(found) { volume = found }
        guard let actions = try? box.nestedContainer(keyedBy: ActionKey.self, forKey: .actions) else { return }
        for action in SoundAction.allCases {
            guard let one = try? actions.nestedContainer(keyedBy: ChoiceKey.self, forKey: ActionKey(action)) else { continue }
            if let found = try? one.decode(Bool.self, forKey: .isOn) { self[action].isOn = found }
            if let found = try? one.decode(SoundID.self, forKey: .sound) { self[action].sound = found }
            self[action].theme = try? one.decode(SoundTheme.self, forKey: .theme)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(isOn, forKey: .isOn)
        try box.encode(theme, forKey: .theme)
        try box.encode(volume, forKey: .volume)
        var actions = box.nestedContainer(keyedBy: ActionKey.self, forKey: .actions)
        for action in SoundAction.allCases {
            var one = actions.nestedContainer(keyedBy: ChoiceKey.self, forKey: ActionKey(action))
            try one.encode(self[action].isOn, forKey: .isOn)
            try one.encode(self[action].sound, forKey: .sound)
            try one.encode(self[action].theme?.rawValue ?? "", forKey: .theme)
        }
    }
}
