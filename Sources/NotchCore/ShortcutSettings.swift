/// The shortcuts the owner has chosen. Whatever he has not touched has the usual one.
public struct ShortcutSettings: Codable, Equatable, Sendable {
    /// Nil inside: he wants none.
    private var choices: [ShortcutAction: HotKey?] = [:]

    public init() {}

    /// What works. No shortcut belongs to two: one that was chosen is stronger than a usual one.
    public var active: [ShortcutAction: HotKey] {
        var active: [ShortcutAction: HotKey] = [:], taken: Set<HotKey> = []
        for action in ShortcutAction.allCases {
            if let key = choices[action] ?? nil, taken.insert(key).inserted { active[action] = key }
        }
        for action in ShortcutAction.allCases where choices[action] == nil {
            if let key = action.usual, taken.insert(key).inserted { active[action] = key }
        }
        return active
    }

    public subscript(action: ShortcutAction) -> HotKey? { active[action] }

    /// Nil: none.
    public mutating func set(_ key: HotKey?, for action: ShortcutAction) {
        if key == action.usual { choices.removeValue(forKey: action) } else { choices.updateValue(key, forKey: action) }
    }

    /// Whose it is already.
    public func owner(of key: HotKey, besides action: ShortcutAction) -> ShortcutAction? {
        active.first { $0.value == key && $0.key != action }?.key
    }

    // MARK: - Coding

    private static let none = "none"

    /// Those of another version are passed over.
    private struct ActionKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ action: ShortcutAction) { stringValue = action.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// One wrong value does not lose the others.
    public init(from decoder: any Decoder) throws {
        guard let box = try? decoder.container(keyedBy: ActionKey.self) else { return }
        for action in ShortcutAction.allCases {
            if let key = try? box.decode(HotKey.self, forKey: ActionKey(action)), key.isPossible {
                set(key, for: action)
            } else if (try? box.decode(String.self, forKey: ActionKey(action))) == Self.none {
                set(nil, for: action)
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: ActionKey.self)
        for (action, choice) in choices {
            if let key = choice { try box.encode(key, forKey: ActionKey(action)) } else { try box.encode(Self.none, forKey: ActionKey(action)) }
        }
    }

    // MARK: - Before there were many

    /// Then only the microphone of the hints had one.
    enum OldKey: String, CodingKey { case key }

    init(old box: KeyedDecodingContainer<OldKey>) {
        if let key = try? box.decode(HotKey.self, forKey: .key), key.isPossible { set(key, for: .microphone) }
    }
}
