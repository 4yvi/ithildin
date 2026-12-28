import AppKit
import CountryCore
import IthildinKit
import Network
import NotchCore

/// Which country the connection comes out of. While the part is on and the screen is awake, the address is checked every
/// second and whenever the network changes, and the country is asked for when the address is another one.
@MainActor
final class CountryService: CountryProviding {
    /// Seconds from the beginning of one check to the next.
    struct Delays {
        var between = 1.0
        /// While the service of the addresses does not answer.
        var silent = 3.0
        /// For an answer out of a file.
        var fromFile = 30.0
        /// Changes of the network come in bursts.
        var settle = 0.03
        /// Between two questions to the service of the countries. `CountryPlan` counts them too, FlagSentry may be asking as well.
        var gap = 0.5
        /// Between two questions to it in place of the service of the addresses.
        var ownGap = 3.0
    }

    var onChange: () -> Void = {}
    var state: CountryState { plan.tracker.state }
    var otherProgram: String? { programs.isRunning(.flagSentry) ? OtherPrograms.Program.flagSentry.name : nil }

    var settings: Settings {
        didSet { if isStarted { isOn ? wake() : sleep() } }
    }

    private let programs: OtherPrograms, lookup: CountryLookup, clock: WallClock, delays: Delays
    private var plan: CountryPlan
    private var isStarted = false
    private var isAwake = false
    private var isOnline = true
    /// The display or the whole Mac: there is nobody to tell.
    private var isScreenAsleep = false
    private var monitor: NWPathMonitor?
    private var observers: [any NSObjectProtocol] = []
    private var timer: Timer?
    private var request: Task<Void, Never>?
    private var lastStart = Date.distantPast

    init(
        lookup: CountryLookup, programs: OtherPrograms, settings: Settings, clock: WallClock = .live, delays: Delays = Delays()
    ) {
        self.lookup = lookup
        self.programs = programs
        self.settings = settings
        self.clock = clock
        self.delays = delays
        plan = CountryPlan(asksAddress: lookup.address != nil, gap: delays.gap, ownGap: delays.ownGap)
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
        if isAwake { return }
        isAwake = true
        if lookup.usesNetwork { watch() }
        check()
    }

    /// Nothing is asked while nobody wants to know.
    private func sleep() {
        isAwake = false
        monitor?.cancel()
        monitor = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        halt()
        (isOnline, isScreenAsleep) = (true, false)
    }

    private func watch() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.networkChanged(isOnline: isOnline) } }
        }
        monitor.start(queue: DispatchQueue(label: "ithildin.network"))
        self.monitor = monitor
        let changes = [
            (NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.willSleepNotification, true),
            (NSWorkspace.screensDidWakeNotification, false), (NSWorkspace.didWakeNotification, false)
        ]
        observers = changes.map { name, isAsleep in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenChanged(isAsleep: isAsleep) }
            }
        }
    }

    /// The question on its way is forgotten together with its answer, and so are the connections.
    private func halt() {
        timer?.invalidate()
        timer = nil
        request?.cancel()
        request = nil
        lookup.reset()
    }

    func networkChanged(isOnline: Bool) {
        if !isAwake { return }
        self.isOnline = isOnline
        halt()
        change { plan.networkChanged(isOnline: isOnline) }
        // Without a network the next change of it begins it all again.
        schedule(after: delays.settle)
    }

    func screenChanged(isAsleep: Bool) {
        if !isAwake || isAsleep == isScreenAsleep { return }
        isScreenAsleep = isAsleep
        halt()
        check()
    }

    private var mayAsk: Bool { isAwake && isOnline && !isScreenAsleep }

    private func schedule(after seconds: Double) {
        timer?.invalidate()
        timer = nil
        if !mayAsk { return }
        timer = .once(at: Date().addingTimeInterval(seconds), tolerance: seconds / 10) { [weak self] in
            self?.timer = nil
            self?.check()
        }
    }

    private func check() {
        if mayAsk && request == nil && timer == nil { ask(plan.first) }
    }

    /// One question at a time.
    private func ask(_ question: CountryPlan.Question) {
        lastStart = Date()
        let lookup = lookup
        request = Task { [weak self] in
            let answer: CountryPlan.Answer = switch question {
            case .address: .address(await lookup.address?())
            case .country(let ip): .country(of: ip, await lookup.country(ip))
            case .own: .own(await lookup.country(nil))
            }
            if !Task.isCancelled { self?.receive(answer) }
        }
    }

    private func receive(_ answer: CountryPlan.Answer) {
        request = nil
        var next: CountryPlan.Question?
        change { next = plan.receive(answer, now: clock.now()) }
        // Whoever was told may have switched the part off, or on again.
        if !mayAsk || request != nil || timer != nil { return }
        if let next { return ask(next) }
        schedule(after: RateLimiter.delay(lastStart: lastStart, now: Date(), minGap: pause))
    }

    private var pause: Double {
        if lookup.address == nil { return delays.fromFile }
        return plan.isAddressSilent ? delays.silent : delays.between
    }

    private func change(_ edit: () -> Void) {
        let before = plan.tracker
        edit()
        if plan.tracker != before { onChange() }
    }

    // MARK: - The notch

    var states: [StateID: Date] {
        guard plan.isNews, case .known(_, _, _, let changedAt?) = state else { return [:] }
        return [.flag: changedAt]
    }

    func forgetNews() {
        plan.forgetNews()
        onChange()
    }
}
