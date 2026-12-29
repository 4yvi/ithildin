import AVFoundation
import AppKit
import HintCore
import RecorderCore
import ScreenCaptureKit

/// Hears what the Mac plays while nothing is recorded. Keeps nothing. Has to be stopped before a recording begins: that one
/// listens for itself.
final class CallListener: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    enum Event: Equatable, Sendable {
        case on
        /// It tries again by itself.
        case lost
        /// It has given up, or the owner has ended it in the menu of the system.
        case ended(byOwner: Bool)
        /// The permission is missing. Nothing was asked.
        case notAllowed
    }

    private struct Opened: @unchecked Sendable { var stream: SCStream }

    private let queue = DispatchQueue(label: "ithildin.hints.call", qos: .userInitiated)
    private let listener: SoundTap.Listener
    private let onEvent: @Sendable (Event) -> Void
    private var stream: SCStream?
    /// On its way to become that.
    private var opening: SCStream?
    /// One start of it. What an earlier one still brings is not wanted.
    private var number = 0
    private var isOn = false, isOpening = false
    private var plan = RetryPlan(limit: 3)
    private var wake: (any NSObjectProtocol)?

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// `listener`: gets the sound as `.them`, on a thread of its own. `onEvent` comes on any thread.
    init(listener: @escaping SoundTap.Listener, onEvent: @escaping @Sendable (Event) -> Void) { (self.listener, self.onEvent) = (listener, onEvent) }

    deinit { wake.map(NSWorkspace.shared.notificationCenter.removeObserver) }

    /// Returns at once.
    func start() {
        queue.async { [self] in
            if isOn { return }
            // Otherwise the system would show its question in the middle of a call.
            guard CGPreflightScreenCaptureAccess() else { return onEvent(.notAllowed) }
            isOn = true
            plan.reset()
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.async {
                    self.plan.reset()
                    self.open()
                }
            }
            open()
        }
    }

    /// Returns when nothing comes any more. The system may take longer to let go of it, but not longer than 3 seconds.
    func stop() async {
        let old = await withCheckedContinuation { (continuation: CheckedContinuation<Opened?, Never>) in
            queue.async { continuation.resume(returning: self.close()) }
        }
        if let old { _ = await SystemTrack.wait(atMost: 3) { try? await old.stream.stopCapture() } }
    }

    private func close() -> Opened? {
        wake.map(NSWorkspace.shared.notificationCenter.removeObserver)
        (wake, isOn, isOpening, opening) = (nil, false, false, nil)
        number += 1
        defer { stream = nil }
        return stream.map { Opened(stream: $0) }
    }

    // MARK: - On the queue

    private func open() {
        guard isOn, stream == nil, !isOpening else { return }
        isOpening = true
        number += 1
        let number = number
        Task { [weak self] in
            do {
                guard let new = try await self?.begin(number) else { return }
                self?.queue.async { [weak self] in
                    guard let self, isOn, self.number == number else {
                        Task { try? await new.stream.stopCapture() }
                        return
                    }
                    (isOpening, opening, stream) = (false, nil, new.stream)
                    plan.works(at: Self.now)
                    onEvent(.on)
                }
            } catch {
                self?.queue.async { [weak self] in
                    guard let self, isOn, self.number == number else { return }
                    ended(error)
                }
            }
        }
    }

    private func begin(_ number: Int) async throws -> Opened {
        let display = try await SystemTrack.display()
        let stream = SCStream(
            filter: SCContentFilter(display: display, excludingWindows: []), configuration: SystemTrack.settings(), delegate: self
        )
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        let new = Opened(stream: stream)
        // Before it can tell about any trouble.
        queue.async { if self.number == number { self.opening = new.stream } }
        try await stream.startCapture()
        return new
    }

    private func ended(_ error: any Error) {
        (stream, opening, isOpening) = (nil, nil, false)
        number += 1
        let isByOwner = (error as? SCStreamError)?.code == .userStopped
        guard !isByOwner, let pause = plan.pause(at: Self.now) else {
            _ = close()
            return onEvent(.ended(byOwner: isByOwner))
        }
        NSLog("Ithildin does not hear the call: %@", error.localizedDescription)
        onEvent(.lost)
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in self?.open() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, self.stream === stream, let buffer = SystemTrack.buffer(sample) else { return }
        listener(.them, buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let old = Opened(stream: stream)
        queue.async {
            // Not one that has been closed or replaced already.
            if self.isOn, self.stream === old.stream || self.opening === old.stream { self.ended(error) }
        }
    }
}
