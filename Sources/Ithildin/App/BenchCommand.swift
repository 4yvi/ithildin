import AppKit
import LightCore
import NotchCore

/// Measures the cost of the light on the real screen. The limits are those the project has promised.
@MainActor
enum BenchCommand {
    private struct Case {
        var name: String
        var states: [StateID]
        var mode = NotchMode.shut
        var work = WorkEffect.spark
        var burst: BurstEffect?
        var seconds = 4.0
        /// Percent of one core. Nil only reports.
        var limit: Double?
    }

    /// The states of a usual day and all the bursts.
    private static let usual = [
        Case(name: "idle", states: [.idle], seconds: 10, limit: 0.5),
        Case(name: "work, shut", states: [.work], limit: 3),
        Case(name: "rec, shut", states: [.rec], limit: 3),
        Case(name: "rec+work, shut", states: [.rec, .work], limit: 3),
        Case(name: "work, open", states: [.work], mode: .full, limit: 6),
        Case(name: "rec, open", states: [.rec], mode: .full, limit: 6)
    ] + BurstEffect.allCases.map {
        Case(name: "burst \($0.rawValue)", states: [.rec], burst: $0, seconds: $0.durationMs / 1000)
    }

    /// Every way the light can move during work.
    private static let work = WorkEffect.allCases.map {
        Case(name: "work \($0.rawValue)", states: [.work], work: $0, limit: 3)
    }

    static func run(_ controller: NotchController, isAboutWork: Bool) async -> Bool {
        let cases = isAboutWork ? work : usual
        guard controller.clock != nil else {
            print("No screen with a notch, nothing to measure.")
            return false
        }
        // The start of the app is not the rest.
        try? await Task.sleep(for: .seconds(2))
        print("case                 cpu % frames  missed")
        var isGood = true, burstFrames = 0, burstMissed = 0
        for item in cases {
            controller.light.work = item.work
            controller.show(item.states, mode: item.mode, flashes: false) { DemoContent.content(of: $0, among: item.states) }
            // Opening, closing and making the pictures are not what is measured.
            try? await Task.sleep(for: .milliseconds(item.burst == nil ? 900 : 500))
            if let burst = item.burst { controller.fire(item.states[0], count: 1, effect: burst) }
            controller.clock?.resetCounters()
            controller.film?.resetCounters()
            let cpu = cpuSeconds(), start = CACurrentMediaTime()
            try? await Task.sleep(for: .seconds(item.seconds))
            let share = (cpuSeconds() - cpu) / (CACurrentMediaTime() - start) * 100
            // The endless movement goes to the screen in reels, the rest frame by frame.
            let ticks = (controller.clock?.ticks ?? 0) + (controller.film?.frames ?? 0)
            let missed = (controller.clock?.missed ?? 0) + (controller.film?.missed ?? 0)
            let lost = Double(missed) / Double(max(1, ticks + missed)) * 100
            // A burst is too short to be judged alone: two late frames would be more than a fiftieth of it.
            if item.burst != nil {
                burstFrames += ticks
                burstMissed += missed
            }
            let passes = share <= item.limit ?? .infinity && (lost < 2 || item.burst != nil) && (item.states != [.idle] || ticks == 0)
            isGood = isGood && passes
            print(String(
                format: "%@ %6.2f %6d %6.1f%%  %@", item.name.padding(toLength: 19, withPad: " ", startingAt: 0),
                share, ticks, lost, passes ? "ok" : "TOO MUCH"
            ))
            fflush(stdout)
        }
        if burstFrames > 0 {
            let lost = Double(burstMissed) / Double(burstFrames + burstMissed) * 100
            print(String(format: "all bursts together: %d frames, %.1f%% missed  %@", burstFrames, lost, lost < 2 ? "ok" : "TOO MUCH"))
            isGood = isGood && lost < 2
        }
        return isGood
    }

    /// Time of all threads of this process.
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
