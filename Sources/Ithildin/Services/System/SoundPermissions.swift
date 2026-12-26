import AVFoundation
import CalendarCore
import CoreGraphics

/// The two permissions of a recording as they are now.
struct SoundPermissions: Equatable {
    var microphone = AccessState.unknown
    /// The system does not tell a refusal from a question that has not been asked.
    var hasCallAudio = false

    var state: AccessState { microphone == .granted && !hasCallAudio ? .unknown : microphone }
    var lacksOnlyCallAudio: Bool { microphone == .granted && !hasCallAudio }
}

enum SystemSoundPermissions {
    /// Looking never shows a question.
    static func look() -> SoundPermissions {
        let microphone: AccessState = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .unknown
        default: .denied
        }
        return SoundPermissions(microphone: microphone, hasCallAudio: CGPreflightScreenCaptureAccess())
    }
}
