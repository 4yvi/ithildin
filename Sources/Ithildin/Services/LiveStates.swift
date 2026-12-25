import AppKit
import NotchCore

/// Gathers the states of the real services, keeps them in the order they came and lets the good news go in time.
@MainActor
final class LiveStates: StateProviding {
    struct Source {
        /// What is on now, with the moment it last came up. A later moment is news: its time begins again.
        var states: () -> [StateID: Date]
        /// The time of a state is over. The source has to take it back.
        var expire: (StateID) -> Void
    }

    var onChange: () -> Void = {}
    var calendar: Calendar { clock.calendar() }
    var now: Date { clock.now() }

    private let sources: [Source]
    private let clock: WallClock
    private var order: [StateID] = []
    private var moments: [StateID: Date] = [:]
    private var lifetimes = Lifetimes()
    private var timer: Timer?
    /// The panel or a card is open.
    private var isOpen = false

    init(sources: [Source], clock: WallClock = .live) {
        self.sources = sources
        self.clock = clock
    }

    /// Asked right after a service has changed, so it looks at them itself.
    var active: [StateID] {
        gather()
        return order.isEmpty ? [.idle] : order
    }

    func presentationChanged(_ presentation: Presentation) {
        if isOpen == (presentation.mode != .shut) { return }
        isOpen.toggle()
        gather()
    }

    private func gather() {
        var found: [StateID: Date] = [:]
        for source in sources { found.merge(source.states(), uniquingKeysWith: max) }
        let news = found.keys.filter { !order.contains($0) }.sorted { found[$0, default: now] > found[$1, default: now] }
        order = news + order.filter { found[$0] != nil }
        lifetimes.update(active: order, isOpen: isOpen, now: now)
        for (id, moment) in found where moments[id].map({ $0 < moment }) == true {
            lifetimes.update(active: order, isOpen: isOpen, now: now, renewed: id)
        }
        moments = found
        schedule()
    }

    /// One look at the right moment. No timer at rest.
    private func schedule() {
        let next = lifetimes.nextDeadline
        if timer?.fireDate == next { return }
        timer?.invalidate()
        timer = next.map { next in
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.expire() } }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    private func expire() {
        timer = nil
        for id in lifetimes.expired(now: now) { sources.forEach { $0.expire(id) } }
        // Whatever could not go now is looked at again with the next change, not in a loop.
    }

    func secondPassed() {}
    func open(_ link: URL) { NSWorkspace.shared.open(link) }
}
