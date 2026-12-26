import AppKit
import AVFoundation
import CalendarCore
import CoreGraphics

/// The two permissions a recording needs. Looking at them never shows a question, only `ask` does.
@MainActor
struct SoundAccess {
    var state: @MainActor () -> AccessState
    /// Calls back when the answer about the microphone is known. The one about the sound of calls comes later, in the
    /// settings of the system.
    var ask: @MainActor (@escaping @MainActor () -> Void) -> Void

    static let real = SoundAccess(state: look, ask: ask)

    private static func look() -> AccessState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: CGPreflightScreenCaptureAccess() ? .granted : .unknown
        case .notDetermined: .unknown
        default: .denied
        }
    }

    private static func ask(_ done: @escaping @MainActor () -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            openSettings("Privacy_Microphone")
            done()
        case .authorized:
            askForCalls()
            done()
        default:
            Task {
                if await AVCaptureDevice.requestAccess(for: .audio) { askForCalls() }
                done()
            }
        }
    }

    private static func askForCalls() {
        // The system asks only once.
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
    }

    private static func openSettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }
}
