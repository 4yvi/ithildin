import AVFoundation
import Foundation
import HintCore
import SpeechCore
import Synchronization
import Testing
@testable import Ithildin

/// The helpers and the sound of the live hints, without a model and without a microphone.
@MainActor
struct ChildProcessTests {
    private func child(
        _ script: String, lines: Shared<[String]> = Shared([]), end: Shared<ChildProcess.End?> = Shared(nil)
    ) throws -> ChildProcess {
        try ChildProcess(.init(program: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script])) { line in
            lines.edit { $0.append(String(bytes: line, encoding: .utf8) ?? "?") }
        } onEnd: { end.value = $0 }
    }

    /// One that waits to be buried by somebody else counts as gone.
    private func isAlive(_ pid: pid_t) -> Bool {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size && info.pbsi_status != SZOMB
    }

    @Test func writingToOneThatHasDiedDoesNotEndTheApp() async throws {
        let lines = Shared<[String]>([]), end = Shared<ChildProcess.End?>(nil)
        let child = try child("read -r first; echo \"$first\"; echo 'no memory' >&2; kill -9 $$", lines: lines, end: end)
        // More than a pipe holds: a part of it still waits when the child dies.
        child.write(Data("moon\n".utf8) + Data(count: 1_000_000))
        try await until { end.value != nil }
        #expect(lines.value == ["moon"] && end.value?.signal == SIGKILL && end.value?.lastLine == "no memory")
        #expect(!child.isRunning && !child.write(Data(count: 10)) && child.waitingBytes == 0)
    }

    @Test func everythingArrivesInItsOrder() async throws {
        let lines = Shared<[String]>([]), end = Shared<ChildProcess.End?>(nil)
        let child = try child("sleep 0.2; wc -c; pwd >&3 || echo shut", lines: lines, end: end)
        for _ in 0..<30 { #expect(child.write(Data(count: 100_000))) }
        #expect(!child.write(Data(count: 2_000_000)) && child.write(Data(count: 2_000_000), isUrgent: true))
        child.closeInput()
        try await until { end.value != nil }
        // The lifeline is not for the child.
        #expect(lines.value.map { $0.trimmingCharacters(in: .whitespaces) } == ["5000000", "shut"] && end.value?.code == 0)
    }

    @Test func eachHangsOnALifelineOfItsOwn() async throws {
        let lines = Shared<[String]>([]), end = Shared<ChildProcess.End?>(nil), otherEnd = Shared<ChildProcess.End?>(nil)
        let first = try child("sleep 60 & echo $!; trap '' TERM; wait; sleep 60", lines: lines, end: end)
        let second = try child("exec sleep 60", end: otherEnd)
        try await until { !lines.value.isEmpty }
        let grandchild = try #require(pid_t(lines.value[0]))
        #expect(isAlive(first.identifier) && isAlive(grandchild))
        first.cutLifeline()
        try await until { end.value != nil && !isAlive(grandchild) }
        #expect(isAlive(second.identifier) && second.isRunning && otherEnd.value == nil)
        // It does not look at its input, but it listens to SIGTERM.
        second.stop()
        try await until { otherEnd.value != nil }
        #expect(otherEnd.value?.signal == SIGTERM && !isAlive(second.identifier))
    }
}

@MainActor
struct LiveSpeechTests {
    private func buffer(_ seconds: Double, channels: AVAudioChannelCount = 2, isInterleaved: Bool = true) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: channels, interleaved: isInterleaved))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000)))
        buffer.frameLength = buffer.frameCapacity
        for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            part.mData?.assumingMemoryBound(to: Float.self).update(repeating: 0.5, count: Int(part.mDataByteSize) / 4)
        }
        return buffer
    }

    @Test func theSoundNeverWaitsForTheHints() async throws {
        let feed = LiveFeed(), tap = SoundTap(), gate = DispatchSemaphore(value: 0), hasBegun = Shared(false), sound = try buffer(0.1)
        // Nobody listens yet.
        tap.offer(.them, sound)
        feed.open { _, _ in
            hasBegun.value = true
            gate.wait()
            return true
        }
        tap.connect { feed.offer($0, $1) }
        tap.offer(.them, sound)
        try await until { hasBegun.value }
        var times: [Duration] = []
        for _ in 0..<100 { times.append(ContinuousClock().measure { tap.offer(.them, sound) }) }
        // The Mac may take the thread away once. A wait would be seen in all of them.
        #expect(times.sorted()[90] < .milliseconds(1), "\(times.sorted().suffix(3))")
        #expect(abs(feed.dropped - 5.1) < 0.2)
        feed.close()
        for _ in 0..<200 { gate.signal() }
    }

    /// A listener that is kept the wrong way gets a layer deeper with every buffer, and after minutes the stack is full.
    @Test func aLongRecordingDoesNotFillTheStack() throws {
        let tap = SoundTap(), count = Atomic(0), done = DispatchSemaphore(value: 0)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        nonisolated(unsafe) let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16))
        tap.connect { _, _ in count.add(1, ordering: .relaxed) }
        // An hour of both sides, on a thread with the stack of a queue.
        let thread = Thread {
            for _ in 0..<180_000 {
                tap.offer(.them, buffer)
                tap.offer(.me, buffer)
            }
            done.signal()
        }
        thread.stackSize = 512 << 10
        thread.start()
        #expect(done.wait(timeout: .now() + 30) == .success && count.load(ordering: .relaxed) == 360_000)
    }

    @Test func anySoundBecomesFramesAndThenSilence() async throws {
        let feed = LiveFeed(), frames = Shared<[LiveFrame]>([])
        feed.open { data, _ in
            var rest = data
            let frame = try? LiveFrame { count in
                defer { rest = Data(rest.dropFirst(count)) }
                return Array(rest.prefix(count))
            }
            if let frame { frames.edit { $0.append(frame) } }
            return true
        }
        feed.offer(.me, try buffer(0.5), end: 0.5)
        feed.offer(.them, try buffer(0.5, channels: 2, isInterleaved: false), end: 0.5)
        try await until { frames.value.filter { $0.stream == 0 }.count > 1 }
        for stream in [0, 1] {
            let all = frames.value.filter { $0.stream == stream }, first = try #require(all.first)
            #expect(first.start == 0 && abs(first.seconds - 0.5) < 0.01 && abs(first.samples[4000] - 0.5) < 0.01)
            #expect(all.dropFirst().allSatisfy { $0.start >= 0.5 && $0.samples.allSatisfy { $0 == 0 } })
        }
        feed.close()
    }

    /// A program that says these reports and then does something else. Every start leaves a line in `starts`.
    private func speech(_ reports: [SpeechReport], then end: String, in folder: URL, pauses: [Double] = [0.05], onLaunch: @escaping @MainActor () -> Void = {}) throws -> LiveSpeech {
        let program = folder.appendingPathComponent("helper")
        try reports.reduce(Data()) { try $0 + $1.line }.write(to: folder.appendingPathComponent("said"))
        try Data("#!/bin/sh\necho x >> '\(folder.path)/starts'\ncat '\(folder.path)/said'\n\(end)\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return LiveSpeech(pauses: pauses) {
            onLaunch()
            return LiveSpeech.Launch(program: program, files: [:], isBeside: false)
        }
    }

    @Test func aBrokenHelperIsTriedAgainUntilItWorks() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // The fourth one stays.
        let end = "[ $(wc -l < '\(folder.path)/starts') -gt 3 ] && exec cat >/dev/null; echo 'no memory' >&2; exit 1"
        let live = try speech([.ready, .speech(track: 1, start: 0)], then: end, in: folder)
        var events: [LiveSpeech.Event] = []
        live.onEvent = { events.append($0) }
        live.start()
        // Whoever waits for the end of the phrase hears that there is none. One failure is not worth a word.
        let one: [LiveSpeech.Event] = [.ready, .speech(.me, start: 0), .quiet(.me)], broken = one + [.failed("no memory")]
        try await until { events.count == one.count + 2 * broken.count + 2 }
        #expect(events == one + broken + broken + one.dropLast() && live.isOn && live.isReady)
        live.stop()
    }

    /// Nobody knows which of the two models it was.
    @Test func aBrokenHelperGoesOnWithoutTinyASR() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("helper"), live = LiveSpeech(pauses: [0.02]) { .init(program: program, files: [:], quick: "/moon/ear", isBeside: false) }
        try Data("#!/bin/sh\necho \"$*\" >> '\(folder.path)/starts'\ncase \"$*\" in *--quick*) echo 'no memory' >&2; exit 1;; *) exec cat >/dev/null;; esac\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        func starts() -> [Bool] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map { $0.contains("--quick") } }
        var events: [LiveSpeech.Event] = []
        live.onEvent = { events.append($0) }
        live.start()
        try await until { starts().count == 2 }
        #expect(starts() == [true, false] && events == [.lostQuickEar("no memory")])
        live.stop()
    }

    @Test func theWaitForTheNextTryEndsWithAStopOrAStart() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var launches = 0, failures = 0
        // Nobody sits through the second wait: only a start can end it. The third is over in a moment, if nothing ends it.
        let live = try speech([], then: "exit 1", in: folder, pauses: [0.02, 600, 0.1]) { launches += 1 }
        live.onEvent = { [unowned live] in
            guard case .failed = $0 else { return }
            failures += 1
            // Right here the third wait has just begun, however busy the Mac is.
            if failures == 2 { live.stop() }
        }
        live.start()
        try await until(within: 30) { failures == 1 }
        #expect(launches == 2)
        live.start()
        try await until(within: 30) { failures == 2 }
        #expect(launches == 3 && !live.isOn)
        try await Task.sleep(for: .milliseconds(500))
        #expect(launches == 3 && !live.isOn)
    }

    @Test func aTimeThatCannotBeIsNoPhrase() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func phrase(_ start: Double, _ end: Double) -> SpeechReport { .phrase(track: 0, start: start, end: end, text: "The moon base is ready") }
        let wrong = [phrase(0, 1e300), phrase(-1e300, 0), phrase(-1, 0), phrase(0, 3600), phrase(0.1, 0)]
        let live = try speech([.speech(track: 0, start: 1e300)] + wrong + [phrase(0, 0.1)], then: "cat >/dev/null", in: folder)
        var events: [LiveSpeech.Event] = []
        live.onEvent = { events.append($0) }
        live.start()
        try await until { events.count == wrong.count + 1 }
        #expect(events.dropLast().allSatisfy { $0 == .quiet(.them) })
        #expect(events.last == .phrase(HeardPhrase(voice: .them, start: 0, end: 0.1, text: "The moon base is ready")))
        live.stop()
        #expect([.nan, .infinity, -.infinity, 1e300, -1e300].allSatisfy { HintService.milliseconds($0) == 0 } && HintService.milliseconds(1.5) == 1500)
    }

    @Test func aFlushIsAlwaysAnswered() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Reads the 16 bytes of the flush and breaks.
        let live = try speech([.ready], then: "head -c 16 >/dev/null; exit 1", in: folder)
        var events: [LiveSpeech.Event] = []
        live.onEvent = { events.append($0) }
        live.flush(.me)
        #expect(events == [.quiet(.me)])
        live.start()
        try await until { live.isReady }
        live.flush(.them)
        try await until { events.count > 2 }
        #expect(events.prefix(3) == [.quiet(.me), .ready, .quiet(.them)])
        live.stop()
    }

    @Test func aStoppedHelperIsGoneAndSaysNothing() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let live = try speech([.ready, .phrase(track: 0, start: 0, end: 0.5, text: "The moon base is ready")], then: "cat >/dev/null", in: folder)
        var events: [LiveSpeech.Event] = []
        live.onEvent = { events.append($0) }
        live.start()
        try await until { events.count == 2 }
        #expect(events.last == .phrase(HeardPhrase(voice: .them, start: 0, end: 0.5, text: "The moon base is ready")))
        let pid = try #require(live.processIdentifier)
        live.stop()
        try await until { kill(pid, 0) != 0 }
        #expect(events.count == 2 && !live.isOn)
    }
}
