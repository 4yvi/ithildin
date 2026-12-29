/// Situations with several things at once, for `--mix` and the pictures.
public struct DemoMix: Equatable, Sendable {
    /// The newest first.
    public var states: [StateID]
    /// The minute of the made-up day.
    public var minute: Int
    /// Which meeting of that day is the one on the call.
    public var meeting: Int

    init(_ states: [StateID], _ minute: Int, _ meeting: Int = 1) {
        self.states = states
        self.minute = minute
        self.meeting = meeting
    }

    public static let all: [DemoMix] = [
        // Claude and the calendar
        DemoMix([.soon, .work], 742), DemoMix([.ask, .soon], 742), DemoMix([.done, .soon], 742),
        DemoMix([.offer, .work], 750), DemoMix([.ask, .work], 738),
        // A recording and Claude
        DemoMix([.rec, .work], 767), DemoMix([.ask, .rec], 767), DemoMix([.done, .rec], 767),
        // Several meetings
        DemoMix([.soon, .rec], 785), DemoMix([.also, .rec], 796), DemoMix([.offer, .call], 796, 2), DemoMix([.soon, .call], 785),
        // Transcripts
        DemoMix([.soon, .trans], 888, 2), DemoMix([.rec, .trans], 905, 3), DemoMix([.trans, .work], 830, 2),
        DemoMix([.ready, .rec], 905, 3),
        // The country and the sync
        DemoMix([.flag, .rec], 767), DemoMix([.sync, .work], 738), DemoMix([.last, .rec], 794), DemoMix([.last, .work], 749),
        DemoMix([.soon, .sync], 742),
        // Everything
        DemoMix([.ask, .rec, .soon, .trans, .sync], 785),
        // With hints
        DemoMix([.hint], 735), DemoMix([.work, .hint], 738), DemoMix([.rec, .hint], 767), DemoMix([.call, .hint], 767),
        DemoMix([.ask, .rec, .hint], 767), DemoMix([.soon, .rec, .hint], 785), DemoMix([.trans, .hint], 830, 2),
        DemoMix([.ask, .rec, .soon, .trans, .sync, .hint], 785)
    ]

    /// The most telling moment for a set of states.
    public static func minute(for states: [StateID]) -> Int {
        if let mix = all.first(where: { $0.states == states }) { return mix.minute }
        if states.contains(.begun) { return states.contains(.rec) || states.contains(.call) ? 795 : 750 }
        if states.contains(.stop) { return 810 }
        if states.contains(.also) { return 796 }
        if states.contains(.rec) || states.contains(.call) { return 767 }
        if states.contains(.offer) { return 750 }
        if states.contains(.last) { return 749 }
        return 738
    }
}
