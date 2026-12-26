import AppKit
import AVFoundation
import CoreGraphics

/// The two permissions a recording needs. Looking at them never shows a question, only `ask` does.
@MainActor
struct SoundAccess {
    var permissions: @MainActor () -> SoundPermissions
    /// Calls back when the answer about the microphone is known. The one about the sound of calls comes later, in the
    /// settings of the system.
    var ask: @MainActor (@escaping @MainActor () -> Void) -> Void

    static let real = SoundAccess(permissions: SystemSoundPermissions.look, ask: ask)

    private static func ask(_ done: @escaping @MainActor () -> Void) {
        switch SystemSoundPermissions.look().microphone {
        case .denied:
            openSettings("Privacy_Microphone")
            done()
        case .granted:
            askForCalls()
            done()
        case .unknown:
            Task {
                if await AVCaptureDevice.requestAccess(for: .audio) { askForCalls() }
                done()
            }
        }
    }

    private static func askForCalls() {
        // The system asks only once.
        if !SystemSoundPermissions.look().hasCallAudio && !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
    }

    private static func openSettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }
}
