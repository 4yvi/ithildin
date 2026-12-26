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

@MainActor
protocol SoundPermissionReading {
    /// Looking never shows a question.
    var permissions: SoundPermissions { get }
}

struct SystemSoundPermissions: SoundPermissionReading {
    var permissions: SoundPermissions {
        let microphone: AccessState = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .unknown
        default: .denied
        }
        return SoundPermissions(microphone: microphone, hasCallAudio: CGPreflightScreenCaptureAccess())
    }
}
