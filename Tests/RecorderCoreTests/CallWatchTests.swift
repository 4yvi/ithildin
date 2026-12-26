import Foundation
import Testing
@testable import RecorderCore

struct CallWatchTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private static let zoom = "us.zoom.xos", chrome = "com.google.Chrome"

    private func snapshot(_ processes: [AudioProcess], running: [String] = [zoom, chrome]) -> AudioSnapshot {
        AudioSnapshot(processes: processes, runningApps: Set(running))
    }

    private func zoom(input: Bool, output: Bool) -> AudioSnapshot { snapshot([AudioProcess(bundleID: Self.zoom, usesInput: input, usesOutput: output)]) }
    private var speaking: AudioSnapshot { zoom(input: true, output: true) }
    private var muted: AudioSnapshot { zoom(input: false, output: true) }
    private var silent: AudioSnapshot { zoom(input: false, output: false) }

    private func call() -> CallWatch {
        var watch = CallWatch()
        #expect(watch.update(speaking, now: start).isEmpty && watch.deadline == start + 3)
        #expect(watch.update(speaking, now: start + 3) == [.started(app: Self.zoom)] && watch.isOn && watch.deadline == nil)
        return watch
    }

    /// The browser listens in one process and plays in another.
    @Test func whatPlaysTooIsACallSooner() {
        let input = AudioProcess(bundleID: Self.chrome, usesInput: true), output = AudioProcess(bundleID: Self.chrome + ".helper", usesInput: false, usesOutput: true)
        var watch = CallWatch()
        _ = watch.update(snapshot([input]), now: start)
        #expect(watch.update(snapshot([input]), now: start + 5).isEmpty && watch.deadline == start + 10)
        // From the start of the microphone, but not before it plays.
        #expect(watch.update(snapshot([input, output]), now: start + 6) == [.started(app: Self.chrome)])
        watch = CallWatch()
        // Something else plays: that is not a call.
        let other = AudioProcess(bundleID: Self.zoom, usesInput: false, usesOutput: true)
        _ = watch.update(snapshot([input, other]), now: start)
        #expect(watch.update(snapshot([input, other]), now: start + 9).isEmpty)
        #expect(watch.update(snapshot([input, other]), now: start + 10) == [.started(app: Self.chrome)])
    }

    @Test func aMutedMicrophoneIsOnlyAHint() {
        var watch = call()
        #expect(watch.update(muted, now: start + 100).isEmpty && watch.deadline == start + 102)
        #expect(watch.update(muted, now: start + 102) == [.quiet(app: Self.zoom)] && watch.lasted == 100)
        // However long it lasts.
        #expect(watch.update(muted, now: start + 9000).isEmpty && watch.deadline == nil)
        #expect(watch.update(speaking, now: start + 9001).isEmpty)
        #expect(watch.update(speaking, now: start + 9004) == [.started(app: Self.zoom)])
    }

    @Test func aProgramThatPlaysNothingEitherHasLetGo() {
        var watch = call()
        _ = watch.update(muted, now: start + 100)
        _ = watch.update(muted, now: start + 102)
        #expect(watch.update(silent, now: start + 110).isEmpty && watch.deadline == start + 112)
        #expect(watch.update(silent, now: start + 112) == [.letGo(app: Self.zoom)] && watch.deadline == nil)
        #expect(watch.update(silent, now: start + 9000).isEmpty)
        #expect(watch.update(muted, now: start + 9001) == [.back(app: Self.zoom)] && !watch.hasLetGo)
    }

    @Test func aProgramThatIsAwayForAMinuteIsGone() {
        var watch = call()
        #expect(watch.update(snapshot([]), now: start + 100).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 102) == [.quiet(app: Self.zoom), .letGo(app: Self.zoom)] && watch.deadline == start + 160)
        #expect(watch.update(snapshot([]), now: start + 159).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 160) == [.gone(app: Self.zoom)])
        #expect(watch.app == nil && watch.deadline == nil)
    }

    @Test func comingBackWithinTheMinuteCounts() {
        var watch = call()
        _ = watch.update(snapshot([]), now: start + 100)
        _ = watch.update(snapshot([]), now: start + 102)
        #expect(watch.update(silent, now: start + 150).isEmpty && watch.deadline == nil)
        #expect(watch.update(snapshot([]), now: start + 155).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 200).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 215) == [.gone(app: Self.zoom)])
    }

    /// The helper of the system lives on when FaceTime has quit.
    @Test func aCarrierDoesNotStandForItsProgram() {
        var watch = CallWatch()
        let voice = AudioProcess(bundleID: "com.apple.avconferenced", usesInput: true), silent = AudioProcess(bundleID: "com.apple.avconferenced", usesInput: false)
        #expect(watch.update(snapshot([voice]), now: start).isEmpty && watch.deadline == nil)
        _ = watch.update(snapshot([voice], running: ["com.apple.FaceTime"]), now: start)
        #expect(watch.update(snapshot([voice], running: ["com.apple.FaceTime"]), now: start + 10) == [.started(app: "com.apple.FaceTime")])
        _ = watch.update(snapshot([silent]), now: start + 30)
        #expect(watch.update(snapshot([silent]), now: start + 90) == [.quiet(app: "com.apple.FaceTime"), .letGo(app: "com.apple.FaceTime"), .gone(app: "com.apple.FaceTime")])
    }

    @Test func helpersBelongToTheirProgram() {
        #expect(CallApps.app(ofProcess: "com.google.Chrome.helper.Renderer") == Self.chrome)
        #expect(CallApps.app(ofProcess: "company.thebrowser.browser.helper") == "company.thebrowser.Browser")
        #expect(CallApps.app(ofProcess: "com.apple.WebKit.GPU") == "com.apple.Safari")
        #expect(CallApps.app(ofProcess: "com.microsoft.teams2") == "com.microsoft.teams2")
        #expect(CallApps.app(ofProcess: "com.google.Chromecast") == nil && CallApps.app(ofProcess: "") == nil && CallApps.app(ofProcess: nil) == nil)
        #expect(AudioProcess(bundleID: nil, parentBundleID: Self.chrome, usesInput: false).app == Self.chrome)
        #expect(AudioProcess(bundleID: "com.apple.VoiceMemos", usesInput: true).app == nil)
    }

    /// Another program takes the call over only after the first one has fallen silent.
    @Test func anotherCall() {
        var watch = call()
        let other = AudioProcess(bundleID: "com.google.Chrome.helper", usesInput: true, usesOutput: true)
        let both = snapshot([other, AudioProcess(bundleID: Self.zoom, usesInput: false, usesOutput: true)])
        #expect(watch.update(both, now: start + 30).isEmpty)
        #expect(watch.update(both, now: start + 32) == [.quiet(app: Self.zoom)])
        #expect(watch.update(both, now: start + 33).isEmpty)
        #expect(watch.update(both, now: start + 36) == [.started(app: Self.chrome)])
    }

    /// While the program of the recording can be seen, nobody takes its place. It comes back at once.
    @Test func theRecordedProgramKeepsItsPlace() {
        var watch = call()
        watch.recorded = Self.zoom
        let other = AudioProcess(bundleID: Self.chrome, usesInput: true, usesOutput: true)
        let both = snapshot([other, AudioProcess(bundleID: Self.zoom, usesInput: false, usesOutput: true)])
        _ = watch.update(both, now: start + 30)
        #expect(watch.update(both, now: start + 32) == [.quiet(app: Self.zoom)])
        #expect(watch.update(both, now: start + 5000).isEmpty && watch.app == Self.zoom)
        let onlyMicrophone = zoom(input: true, output: false)
        _ = watch.update(onlyMicrophone, now: start + 5001)
        #expect(watch.update(onlyMicrophone, now: start + 5004) == [.started(app: Self.zoom)])
        // Now it is gone, and the other one speaks on.
        _ = watch.update(snapshot([other]), now: start + 6000)
        #expect(watch.update(snapshot([other]), now: start + 6002) == [.quiet(app: Self.zoom), .letGo(app: Self.zoom)])
        _ = watch.update(snapshot([other]), now: start + 6003)
        #expect(watch.update(snapshot([other]), now: start + 6006) == [.started(app: Self.chrome)])
    }

    @Test func aShortVoiceMessageIsNoCall() {
        var watch = CallWatch()
        let voice = zoom(input: true, output: false)
        for begin in [0.0, 30, 60] {
            for second in 0...9 { #expect(watch.update(voice, now: start + begin + Double(second)).isEmpty) }
            #expect(watch.update(silent, now: start + begin + 9.5).isEmpty && watch.deadline == nil)
        }
        // Two programs after each other are not one call.
        _ = watch.update(voice, now: start + 100)
        let chrome = snapshot([AudioProcess(bundleID: Self.chrome, usesInput: true)])
        #expect(watch.update(chrome, now: start + 108).isEmpty && watch.update(chrome, now: start + 115).isEmpty)
        // The owner knows better.
        watch.beginNow()
        #expect(watch.isOn && watch.app == Self.chrome && watch.deadline == nil)
        _ = watch.update(snapshot([]), now: start + 130)
        #expect(watch.update(snapshot([]), now: start + 190) == [.quiet(app: Self.chrome), .letGo(app: Self.chrome), .gone(app: Self.chrome)])
        #expect(watch.lasted == 22)
    }
}
