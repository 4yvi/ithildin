import IthildinKit
import LightCore

/// The flash of one state, when it is not that of all events.
public enum OwnBurst: Hashable, Sendable {
    case off
    case effect(BurstEffect)
}

/// The light of one state for as long as it lasts, when it is not the usual one.
public enum LastingLight: Hashable, Sendable {
    case blink
    case work(WorkEffect)
}

extension OwnBurst: RawRepresentable, CaseIterable {
    public static let allCases: [OwnBurst] = [.off] + BurstEffect.allCases.map(OwnBurst.effect)

    public init?(rawValue: String) {
        guard let found = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = found
    }

    public var rawValue: String { if case .effect(let effect) = self { effect.rawValue } else { "off" } }
}

extension LastingLight: RawRepresentable, CaseIterable {
    public static let allCases: [LastingLight] = WorkEffect.allCases.map(LastingLight.work) + [.blink]

    public init?(rawValue: String) {
        guard let found = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = found
    }

    public var rawValue: String { if case .work(let effect) = self { effect.rawValue } else { "blink" } }
}

extension StateID {
    /// Whether it goes on until its reason is gone. The others are news: they come with a flash and leave by themselves.
    public var lasts: Bool { self != .idle && Lifetimes.seconds(self) == nil }
}

/// What the owner has chosen for single states. Like all the settings it is read without failing.
public struct EffectSettings: Codable, Equatable, Sendable {
    /// Nil: as it is meant to be.
    public struct Choice: Equatable, Sendable {
        public var burst: OwnBurst?
        public var light: LastingLight?

        public init(burst: OwnBurst? = nil, light: LastingLight? = nil) { (self.burst, self.light) = (burst, light) }
    }

    private var choices: [StateID: Choice] = [:]

    public init() {}

    public subscript(state: StateID) -> Choice {
        get { choices[state] ?? Choice() }
        set { choices[state] = newValue == Choice() ? nil : newValue }
    }

    // MARK: - Coding

    private enum ChoiceKey: String, CodingKey { case burst, light }

    /// The names of the states are the keys, those of another version are passed over.
    private struct StateKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ state: StateID) { stringValue = state.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        guard let box = try? decoder.container(keyedBy: StateKey.self) else { return }
        for state in StateID.allCases {
            guard let one = try? box.nestedContainer(keyedBy: ChoiceKey.self, forKey: StateKey(state)) else { continue }
            func read<T: RawRepresentable>(_ key: ChoiceKey) -> T? where T.RawValue == String {
                (try? one.decode(String.self, forKey: key)).flatMap(T.init)
            }
            self[state] = Choice(burst: read(.burst), light: read(.light))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: StateKey.self)
        for (state, choice) in choices {
            var one = box.nestedContainer(keyedBy: ChoiceKey.self, forKey: StateKey(state))
            try one.encodeIfPresent(choice.burst?.rawValue, forKey: .burst)
            try one.encodeIfPresent(choice.light?.rawValue, forKey: .light)
        }
    }

    // MARK: - Up to 0.1.2

    /// Then a flash belonged to a whole part of the app, and the only light to choose was that of work. The keys stay in the
    /// file for the version that wrote them.
    enum OldKey: String, CodingKey, CaseIterable {
        case claude = "fx_claude", calendar = "fx_cal", meeting = "fx_meet", mirror = "fx_mirror", flag = "fx_flag", work = "wk"

        var part: Part? {
            switch self {
            case .claude: .claude
            case .calendar: .cal
            case .meeting: .meet
            case .mirror: .mirror
            case .flag: .flag
            case .work: nil
            }
        }
    }

    /// Every state gets what it has had from its part. Chance was stronger than the parts, so with it there was nothing.
    init(old box: KeyedDecodingContainer<OldKey>, isRandom: Bool) {
        for key in OldKey.allCases where !isRandom {
            guard let part = key.part, let burst = try? box.decode(BurstEffect.self, forKey: key) else { continue }
            for state in StateID.allCases where state.spec.part == part && state.spec.bursts > 0 { self[state].burst = .effect(burst) }
        }
        guard let work = try? box.decode(WorkEffect.self, forKey: .work), work != Shine.usualWork else { return }
        for state in StateID.allCases where state.spec.motion == .run { self[state].light = .work(work) }
    }
}

/// How a state shines while it lasts.
public struct Shine: Equatable, Sendable {
    /// The movement of work until the owner chooses another one.
    public static let usualWork = WorkEffect.spark

    public var motion = Motion.idle
    public var work = usualWork
    public var colors = [Palette.grey]
    /// Nil when nobody knows how far it has come.
    public var progress: Double?
    /// The usual light of work waits until a flash is over. Where flashes come one after another it would never be seen.
    public var goesOnUnderBursts = false

    public init() {}

    public func light(_ scene: inout LightScene, _ settings: inout LightSettings) {
        (scene.motion, scene.colors, scene.progress, scene.goesOnUnderBursts) = (motion, colors, progress, goesOnUnderBursts)
        settings.work = work
    }
}

extension Settings {
    /// The flash of a state. Nil when it has none.
    public func burst(of state: StateID) -> BurstEffect? {
        switch effects[state].burst {
        case .off: nil
        case .effect(let effect): effect
        case nil: state.spec.bursts == 0 ? nil : picksRandomBurst ? BurstEffect.allCases.randomElement() : burst
        }
    }

    /// How many flashes tell that it has come up.
    public func burstCount(of state: StateID) -> Int {
        switch effects[state].burst {
        case .off: 0
        case .effect: max(1, state.spec.bursts)
        case nil: state.spec.bursts
        }
    }

    /// The light of a state: the usual one or that of the owner. The last minute and the beginning of a meeting get his only
    /// while they may be loud: not during another call, and not when their endless light is switched off.
    public func shine(of state: StateID, content: StateContent) -> Shine {
        var shine = Shine()
        (shine.motion, shine.progress) = (state.spec.motion, content.progress)
        shine.colors = content.lightColors ?? [state.spec.color]
        let isLoud = state != .last && state != .begun || content.repeatsEffect && keepsLastMinuteLit
        guard state.lasts, isLoud, let own = effects[state].light else { return shine }
        shine.goesOnUnderBursts = state.spec.motion != .run
        switch own {
        case .blink: shine.motion = .blink
        case .work(let effect): (shine.motion, shine.work) = (.run, effect)
        }
        return shine
    }
}
