import CountryCore
import Foundation
import IthildinKit
import Network
import NotchCore

/// Which country the connection comes out of: every 30 seconds and whenever the network changes, while the part is on.
@MainActor
final class CountryService: CountryProviding {
    struct Delays {
        var between = 30.0
        /// Changes of the network come in bursts.
        var settle = 0.03
        /// The service allows 45 requests a minute, and FlagSentry may be asking too.
        var gap = 2.0
    }

    var onChange: () -> Void = {}
    var state: CountryState { tracker.state }
    var otherProgram: String? { programs.isRunning(.flagSentry) ? OtherPrograms.Program.flagSentry.name : nil }

    var settings: Settings {
        didSet { if isStarted { isOn ? wake() : sleep() } }
    }

    private let programs: OtherPrograms, lookup: CountryLookup, clock: WallClock, delays: Delays
    private var tracker = CountryTracker()
    /// The change has not been on the notch for long enough yet.
    private var isNews = false
    private var isStarted = false
    private var isOnline = true
    private var monitor: NWPathMonitor?
    private var timer: Timer?
    private var request: Task<Void, Never>?
    private var asksAgain = false
    private var lastStart: Date?

    init(
        lookup: CountryLookup, programs: OtherPrograms, settings: Settings, clock: WallClock = .live, delays: Delays = Delays()
    ) {
        self.lookup = lookup
        self.programs = programs
        self.settings = settings
        self.clock = clock
        self.delays = delays
    }

    private var isOn: Bool { settings.enabledParts.contains(.flag) }

    func start() {
        isStarted = true
        if isOn { wake() }
    }

    func stop() {
        isStarted = false
        sleep()
    }

    private func wake() {
        if timer != nil || request != nil { return }
        if lookup.usesNetwork && monitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let isOnline = path.status == .satisfied
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.networkChanged(isOnline: isOnline) } }
            }
            monitor.start(queue: DispatchQueue(label: "ithildin.network"))
            self.monitor = monitor
        }
        check()
    }

    /// Nothing is asked while nobody wants to know.
    private func sleep() {
        monitor?.cancel()
        monitor = nil
        timer?.invalidate()
        timer = nil
        request?.cancel()
        request = nil
        asksAgain = false
        isOnline = true
    }

    func networkChanged(isOnline: Bool) {
        self.isOnline = isOnline
        if !isStarted || !isOn { return }
        if isOnline { return schedule(after: delays.settle) }
        // The next change of the network begins it all again.
        timer?.invalidate()
        timer = nil
        change { tracker.lost() }
    }

    private func schedule(after seconds: Double) {
        timer?.invalidate()
        timer = .once(at: Date().addingTimeInterval(seconds), tolerance: seconds > 5 ? 3 : 0) { [weak self] in
            self?.timer = nil
            self?.check()
        }
    }

    /// One request at a time. A change of the network during a request is not lost.
    private func check() {
        if !isStarted || !isOn || !isOnline { return }
        if request != nil {
            asksAgain = true
            return
        }
        let wait = RateLimiter.delay(lastStart: lastStart, now: Date(), minGap: delays.gap)
        if wait > 0 { return schedule(after: wait) }
        lastStart = Date()
        let lookup = lookup
        request = Task { [weak self] in
            let answer: Result<IPLookup, any Error>
            do { answer = .success(try await lookup.ask()) } catch { answer = .failure(error) }
            if !Task.isCancelled { self?.receive(answer) }
        }
    }

    private func receive(_ answer: Result<IPLookup, any Error>) {
        request = nil
        change {
            switch answer {
            // The network may have gone while the answer was on its way.
            case .success(let found) where isOnline: if tracker.found(found, now: clock.now()) { isNews = true }
            default: tracker.lost()
            }
        }
        if !isOnline { return }
        schedule(after: asksAgain ? 0 : delays.between)
        asksAgain = false
    }

    private func change(_ edit: () -> Void) {
        let before = tracker
        edit()
        if tracker != before { onChange() }
    }

    // MARK: - The notch

    var states: [StateID: Date] {
        guard isNews, case .known(_, _, _, let changedAt?) = state else { return [:] }
        return [.flag: changedAt]
    }

    func forgetNews() {
        isNews = false
        onChange()
    }
}
