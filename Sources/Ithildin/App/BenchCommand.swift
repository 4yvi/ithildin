import AppKit
import LightCore
import NotchCore

/// Measures the cost of the light on the real screen. The limits are those the project has promised.
@MainActor
enum BenchCommand {
    enum Subject { case usual, work, hover }

    private struct Case {
        var name: String
        var states: [StateID]
        var mode = NotchMode.shut
        /// Nil is the usual one.
        var light: WorkEffect?
        var burst: BurstEffect?
        var hover: HoverEffect?
        var seconds = 4.0
        /// Percent of one core. Nil only reports.
        var limit: Double?

        /// The glow of a recording and some work effects stand still or are moved by the system, the others need frames.
        var moves: Bool { burst != nil || hover?.isDrawn == true || light?.isDrawn ?? (states[0].spec.motion == .run) }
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
        Case(name: "burst \($0.rawValue)", states: [.rec], burst: $0, seconds: $0.durationMs / 1000, limit: 20)
    }

    /// Every way the light can move while something lasts. A recording lasts for hours.
    private static let work = [StateID.work, .rec].flatMap { state in
        WorkEffect.allCases.map { Case(name: "\(state.rawValue) \($0.rawValue)", states: [state], light: $0, limit: 3) }
    }

    /// The pointer resting on the notch.
    private static let hover = HoverEffect.allCases.map {
        Case(name: "hover \($0.rawValue)", states: [.idle], hover: $0, limit: 20)
    }

    static func run(_ controller: NotchController, world: DemoWorld, settings: SettingsWindowController, subject: Subject) async -> Bool {
        #if DEBUG
        print("This is a debug build, its numbers mean nothing. Use: swift build -c release")
        return false
        #else
        guard controller.clock != nil else {
            print("No screen with a notch, nothing to measure.")
            return false
        }
        controller.ignoresPointer = true
        // The start of the app is not the rest.
        try? await Task.sleep(for: .seconds(2))
        let server = WindowServer(), atRest = await server.share(during: 3)
        print("ticks: frames painted one by one. film: frames painted ahead. server: how much more of a core WindowServer")
        print("takes than at rest, noisy, everything else on the screen is in it too.")
        print("case                 cpu %  ticks missed   film missed  server")
        var isGood = true, burstFrames = 0, burstMissed = 0
        for item in subject == .work ? work : subject == .hover ? hover : usual {
            // From the same place every time. The end of the last case is not a part of this one.
            controller.set([.idle], mode: .shut)
            try? await Task.sleep(for: .milliseconds(800))
            controller.settings.effects[item.states[0]].light = item.light.map(LastingLight.work)
            if let hover = item.hover { controller.settings.hover = hover }
            world.set(item.states)
            controller.set(item.states, mode: item.mode)
            controller.send(.showHint(item.hover != nil))
            // Opening and making the pictures are not what is measured.
            try? await Task.sleep(for: .milliseconds(900))
            controller.clock?.resetCounters()
            controller.film?.resetCounters()
            if let burst = item.burst { controller.fire(item.states[0], count: 1, effect: burst) }
            let cpu = cpuSeconds(), start = CACurrentMediaTime()
            let serverShare = await server.share(during: item.seconds)
            let share = (cpuSeconds() - cpu) / (CACurrentMediaTime() - start) * 100
            let ticks = controller.clock?.ticks ?? 0, missed = controller.clock?.missed ?? 0
            let film = controller.film?.frames ?? 0, filmMissed = controller.film?.missed ?? 0
            let lost = percent(missed, of: ticks), filmLost = percent(filmMissed, of: film)
            // A burst is short: two late frames are more than a fiftieth of it. They are judged together below.
            var problems: [String] = []
            if let limit = item.limit, share > limit { problems.append("more than \(limit) %") }
            if max(lost, filmLost) >= (item.burst == nil ? 2 : 10) { problems.append("misses frames") }
            let isStill = item.states == [.idle] && !item.moves
            if isStill ? ticks + film > 0 : item.moves && ticks + film == 0 {
                problems.append(isStill ? "moves at rest" : "does not move")
            }
            if item.burst != nil {
                burstFrames += ticks
                burstMissed += missed
            }
            isGood = isGood && problems.isEmpty
            print(String(
                format: "%@ %6.2f %6d %5.1f%% %6d %5.1f%% %+7.1f  %@", item.name.padding(toLength: 19, withPad: " ", startingAt: 0),
                share, ticks, lost, film, filmLost, serverShare - atRest, problems.isEmpty ? "ok" : problems.joined(separator: ", ")
            ))
            fflush(stdout)
        }
        if burstFrames > 0 {
            let lost = percent(burstMissed, of: burstFrames)
            print(String(format: "all bursts together: %d frames, %.1f%% missed  %@", burstFrames, lost, lost < 2 ? "ok" : "misses frames"))
            isGood = isGood && lost < 2
        }
        if subject == .usual { isGood = await measure(settings, controller) && isGood }
        return isGood
        #endif
    }

    /// The usual rest: every service is on and nothing happens. Longer than the time between two looks at the country.
    static func rest(_ controller: NotchController) async -> Bool {
        guard controller.clock != nil else {
            print("No screen with a notch, nothing to measure.")
            return false
        }
        controller.ignoresPointer = true
        try? await Task.sleep(for: .seconds(4))
        controller.clock?.resetCounters()
        controller.film?.resetCounters()
        let cpu = cpuSeconds(), start = CACurrentMediaTime()
        try? await Task.sleep(for: .seconds(45))
        let share = (cpuSeconds() - cpu) / (CACurrentMediaTime() - start) * 100
        let ticks = (controller.clock?.ticks ?? 0) + (controller.film?.frames ?? 0), isGood = ticks == 0 && share < 0.5
        print(String(format: "live, at rest %6.3f %% of a core, %d ticks, state %@  %@", share, ticks, controller.main.rawValue, isGood ? "ok" : "too much"))
        return isGood
    }

    /// The previews of the settings move while the window is open. A closed window costs nothing.
    private static func measure(_ settings: SettingsWindowController, _ controller: NotchController) async -> Bool {
        var isGood = true
        controller.set([.idle], mode: .shut)
        for isOpen in [true, false] {
            if isOpen { settings.show(.effects) } else { settings.window?.close() }
            try? await Task.sleep(for: .seconds(1))
            controller.clock?.resetCounters()
            controller.film?.resetCounters()
            let before = settings.clock.ticks, cpu = cpuSeconds(), start = CACurrentMediaTime()
            try? await Task.sleep(for: .seconds(isOpen ? 4 : 10))
            let share = (cpuSeconds() - cpu) / (CACurrentMediaTime() - start) * 100, previews = settings.clock.ticks - before
            let ticks = previews + (controller.clock?.ticks ?? 0) + (controller.film?.frames ?? 0)
            let isFine = isOpen ? previews > 0 : ticks == 0 && share < 0.5 && settings.window == nil
            isGood = isGood && isFine
            print(String(
                format: "%@ %6.2f %6d  %@", (isOpen ? "settings, open" : "settings, closed").padding(toLength: 19, withPad: " ", startingAt: 0),
                share, ticks, isFine ? "ok" : isOpen ? "does not move" : "moves at rest"
            ))
        }
        return isGood
    }

    private static func percent(_ missed: Int, of shown: Int) -> Double { Double(missed) / Double(max(1, shown + missed)) * 100 }

    /// The process that puts all the windows on the screen. It belongs to the system, so `ps` has to be asked.
    private struct WindowServer {
        private let pid = Self.output("/usr/bin/pgrep", ["-x", "WindowServer"]).trimmingCharacters(in: .whitespacesAndNewlines)

        /// Percent of one core.
        func share(during seconds: Double) async -> Double {
            let before = time(), start = CACurrentMediaTime()
            try? await Task.sleep(for: .seconds(seconds))
            let length = CACurrentMediaTime() - start
            return (time() - before) / length * 100
        }

        /// Seconds of work since its start, from "123:45.67".
        private func time() -> Double {
            Self.output("/bin/ps", ["-p", pid, "-o", "time="]).trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        }

        private static func output(_ path: String, _ arguments: [String]) -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = pipe
            guard (try? process.run()) != nil else { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(bytes: data, encoding: .utf8) ?? ""
        }
    }

    /// Time of all threads of this process.
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
