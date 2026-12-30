import CoreAudio
import Foundation
import IOKit

/// How often the microphone of the room may be opened because of a trouble or another device. Seconds of any clock that only runs forward.
struct OpeningLimit {
    static let most = 6, span = 60.0
    private var times: [Double] = [], restsUntil = -Double.infinity

    /// Nil: it may be opened now, and that counts. Otherwise how long it has to wait. `isNew`: the wait begins now.
    /// `isUsual`: another program has let go of it, or the owner has switched the hints on. That does not count, but waits too.
    mutating func pause(at now: Double, isUsual: Bool = false) -> (seconds: Double, isNew: Bool)? {
        if now < restsUntil { return (restsUntil - now, false) }
        if isUsual { return nil }
        times.removeAll { $0 <= now - Self.span }
        if times.count < Self.most {
            times.append(now)
            return nil
        }
        (times, restsUntil) = ([], now + Self.span)
        return (Self.span, true)
    }
}

/// Which microphone listens outside a meeting. The choice of the system stays as it is.
enum Microphones {
    struct Device: Equatable {
        var id: AudioObjectID
        var transport: UInt32?
    }

    enum Choice: Equatable {
        /// The one the system uses, whichever that is. Nil: there is none.
        case usual(AudioObjectID?)
        /// Instead of the usual one.
        case own(AudioObjectID)
        /// Nothing but Bluetooth headphones, and the owner has not agreed to them.
        case nothing

        /// Whether one that was opened as this one may stay open.
        func isFine(for wanted: Choice) -> Bool {
            if case .own(let device) = self, wanted == .usual(device) { return true }
            return self == wanted
        }
    }

    /// Bluetooth headphones play much worse as long as their microphone is open, so the one of the Mac is taken instead of
    /// theirs. `isShut`: with the lid shut the Mac hears nothing. Then theirs is taken only if the owner has agreed.
    static func choice(of devices: [Device], usual: AudioObjectID?, isShut: Bool, withHeadphones: Bool = false) -> Choice {
        guard let transport = devices.first(where: { $0.id == usual })?.transport,
              [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport) else { return .usual(usual) }
        if !isShut, let own = devices.first(where: { $0.transport == kAudioDeviceTransportTypeBuiltIn }) { return .own(own.id) }
        return withHeadphones ? .usual(usual) : .nothing
    }

    static func forRoom(withHeadphones: Bool) -> Choice {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let devices = list(system, kAudioHardwarePropertyDevices).filter {
            !list($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty && number($0, kAudioDevicePropertyDeviceIsAlive) != 0
        }
        return choice(
            of: devices.map { Device(id: $0, transport: number($0, kAudioDevicePropertyTransportType)) },
            usual: number(system, kAudioHardwarePropertyDefaultInputDevice), isShut: isLidShut(), withHeadphones: withHeadphones
        )
    }

    /// Calls when the system uses another microphone. Give the result to `stopWatching`.
    static func watch(on queue: DispatchQueue, _ onChange: @escaping @Sendable () -> Void) -> AudioObjectPropertyListenerBlock {
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        var address = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        return block
    }

    static func stopWatching(on queue: DispatchQueue, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
    }

    private static func isLidShut() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool == true
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func list(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var items = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &items) == noErr else { return [] }
        return Array(items.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector, kAudioObjectPropertyScopeGlobal), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}
