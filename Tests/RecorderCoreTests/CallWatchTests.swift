import Foundation
import Testing
@testable import RecorderCore

struct CallWatchTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private static let zoom = "us.zoom.xos", chrome = "com.google.Chrome"

    private func snapshot(_ processes: [AudioProcess], running: [String] = [zoom, chrome]) -> AudioSnapshot {
        AudioSnapshot(processes: processes, runningApps: Set(running))
    }

    private var speaking: AudioSnapshot { snapshot([AudioProcess(bundleID: Self.zoom, usesInput: true)]) }
    private var muted: AudioSnapshot { snapshot([AudioProcess(bundleID: Self.zoom, usesInput: false)]) }

    private func call() -> CallWatch {
        var watch = CallWatch()
        #expect(watch.update(speaking, now: start).isEmpty && watch.deadline == start + 3)
        #expect(watch.update(speaking, now: start + 3) == [.started(app: Self.zoom)] && watch.isOn && watch.deadline == nil)
        return watch
    }

    @Test func aMutedMicrophoneIsOnlyAHint() {
        var watch = call()
        #expect(watch.update(muted, now: start + 100).isEmpty && watch.deadline == start + 110)
        #expect(watch.update(muted, now: start + 110) == [.quiet(app: Self.zoom)])
        // However long it lasts.
        #expect(watch.update(muted, now: start + 9000).isEmpty && watch.deadline == nil)
        #expect(watch.update(speaking, now: start + 9001).isEmpty)
        #expect(watch.update(speaking, now: start + 9004) == [.started(app: Self.zoom)])
    }

    @Test func aProgramThatLetsGoIsAFactAfterAMinute() {
        var watch = call()
        #expect(watch.update(snapshot([]), now: start + 100).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 110) == [.quiet(app: Self.zoom)] && watch.deadline == start + 160)
        #expect(watch.update(snapshot([]), now: start + 159).isEmpty)
        #expect(watch.update(snapshot([]), now: start + 160) == [.gone(app: Self.zoom)])
        #expect(watch.app == nil && watch.deadline == nil)
    }

    @Test func comingBackWithinTheMinuteCounts() {
        var watch = call()
        _ = watch.update(snapshot([]), now: start + 100)
        _ = watch.update(snapshot([]), now: start + 110)
        #expect(watch.update(muted, now: start + 150).isEmpty && watch.deadline == nil)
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
        #expect(watch.update(snapshot([voice], running: ["com.apple.FaceTime"]), now: start + 3) == [.started(app: "com.apple.FaceTime")])
        _ = watch.update(snapshot([silent]), now: start + 10)
        #expect(watch.update(snapshot([silent]), now: start + 70) == [.quiet(app: "com.apple.FaceTime"), .gone(app: "com.apple.FaceTime")])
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
        let other = AudioProcess(bundleID: "com.google.Chrome.helper", usesInput: true)
        let both = snapshot([other, AudioProcess(bundleID: Self.zoom, usesInput: false)])
        #expect(watch.update(both, now: start + 20).isEmpty)
        #expect(watch.update(both, now: start + 30) == [.quiet(app: Self.zoom)])
        #expect(watch.update(both, now: start + 31).isEmpty)
        #expect(watch.update(both, now: start + 34) == [.started(app: Self.chrome)])
    }
}
