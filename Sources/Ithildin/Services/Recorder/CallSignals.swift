import AppKit
import CoreAudio
import IOKit.audio
import RecorderCore

/// Watches which programs deal with sound.
@MainActor
protocol CallSignalling: AnyObject {
    /// Nil when the sound system does not answer.
    var onSnapshot: (AudioSnapshot?) -> Void { get set }
    func start()
    func stop()
    /// Asks for a fresh snapshot.
    func look()
}

/// The list of Core Audio. It needs no permission, and it tells about most changes itself.
@MainActor
final class CallSignals: CallSignalling {
    var onSnapshot: (AudioSnapshot?) -> Void = { _ in }
    private var listeners: AudioListeners?
    /// FaceTime and Safari leave their sound to the system, which goes on when they quit.
    private var quits: (any NSObjectProtocol)?

    func start() {
        if listeners != nil { return }
        listeners = AudioListeners { [weak self] processes, isOnHeadphones in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(processes, isOnHeadphones) } }
        }
        listeners?.start()
        quits = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    func stop() {
        listeners?.stop()
        quits.map(NSWorkspace.shared.notificationCenter.removeObserver)
        quits = nil
        listeners = nil
    }

    func look() { listeners?.look() }

    private func received(_ processes: [AudioProcess]?, _ isOnHeadphones: Bool) {
        // It may have been on its way while we were stopped.
        guard listeners != nil else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier).filter { CallApps.isCallApp(bundleID: $0) }
        onSnapshot(processes.map { AudioSnapshot(processes: $0, runningApps: Set(running), isOnHeadphones: isOnHeadphones) })
    }
}

/// Where the sound of the Mac comes out.
enum SoundOutput {
    /// Bluetooth and USB count as headphones. A screen, AirPlay and whatever is not known may stand in the room.
    static func isHeadphones(transport: UInt32?, source: UInt32?) -> Bool {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB: true
        case kAudioDeviceTransportTypeBuiltIn: source == UInt32(kIOAudioOutputPortSubTypeHeadphones)
        default: false
        }
    }
}

/// The part that talks to Core Audio, on a queue of its own: the sound system may take its time.
private final class AudioListeners: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ithildin.call-signals", qos: .utility)
    private let onChange: @Sendable ([AudioProcess]?, Bool) -> Void
    private var known: Set<AudioObjectID> = []
    private var microphone = AudioObjectID(kAudioObjectUnknown)
    private var isRunning = false
    private var isLookPlanned = false
    /// Core Audio may call once more after a listener has been taken away, so what it points to is never freed. There is
    /// one of them for each time the watch begins.
    private lazy var pointer = Unmanaged.passRetained(Weak(self)).toOpaque()

    private final class Weak: @unchecked Sendable {
        weak var listeners: AudioListeners?
        init(_ listeners: AudioListeners) { self.listeners = listeners }
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let list: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
        kAudioHardwarePropertyServiceRestarted
    ]
    private static let changed: AudioObjectPropertyListenerProc = { _, _, _, pointer in
        guard let pointer else { return noErr }
        Unmanaged<Weak>.fromOpaque(pointer).takeUnretainedValue().listeners?.look()
        return noErr
    }

    init(onChange: @escaping @Sendable ([AudioProcess]?, Bool) -> Void) { self.onChange = onChange }

    func start() {
        queue.async { [self] in
            isRunning = true
            for selector in Self.list { listen(true, Self.system, selector) }
            read()
        }
    }

    func stop() {
        queue.async { [self] in
            isRunning = false
            for selector in Self.list { listen(false, Self.system, selector) }
            for process in known { listen(false, process, kAudioObjectPropertySelectorWildcard) }
            listen(false, microphone, kAudioDevicePropertyDeviceIsRunningSomewhere)
            (known, microphone) = ([], AudioObjectID(kAudioObjectUnknown))
        }
    }

    /// Changes come in handfuls, one look is enough for all of them.
    func look() {
        queue.async { [self] in
            if isLookPlanned || !isRunning { return }
            isLookPlanned = true
            queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                isLookPlanned = false
                if isRunning { read() }
            }
        }
    }

    private func read() {
        guard let objects = Self.objects() else { return onChange(nil, false) }
        // `kAudioProcessPropertyIsRunningInput` does not tell about its changes, its neighbours do. So: all of them, the one
        // about output too. Whoever must not miss a change also asks now and then.
        for object in Set(objects).subtracting(known) { listen(true, object, kAudioObjectPropertySelectorWildcard) }
        known = Set(objects)
        let device: AudioObjectID = Self.value(Self.system, kAudioHardwarePropertyDefaultInputDevice) ?? AudioObjectID(kAudioObjectUnknown)
        if device != microphone {
            listen(false, microphone, kAudioDevicePropertyDeviceIsRunningSomewhere)
            microphone = device
            listen(true, microphone, kAudioDevicePropertyDeviceIsRunningSomewhere)
        }
        onChange(objects.compactMap { object -> AudioProcess? in
            guard let pid: pid_t = Self.value(object, kAudioProcessPropertyPID), pid != getpid() else { return nil }
            let input: UInt32 = Self.value(object, kAudioProcessPropertyIsRunningInput) ?? 0
            let output: UInt32 = Self.value(object, kAudioProcessPropertyIsRunningOutput) ?? 0
            return AudioProcess(
                bundleID: Self.bundleID(object), parentBundleID: Self.bundleIDOfParent(pid), usesInput: input != 0, usesOutput: output != 0
            )
        }, Self.isOnHeadphones())
    }

    private static func isOnHeadphones() -> Bool {
        guard let device: AudioObjectID = value(system, kAudioHardwarePropertyDefaultOutputDevice), device != kAudioObjectUnknown else { return false }
        return SoundOutput.isHeadphones(
            transport: value(device, kAudioDevicePropertyTransportType),
            source: value(device, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
        )
    }

    private func listen(_ isOn: Bool, _ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        if object == kAudioObjectUnknown { return }
        let isWild = selector == kAudioObjectPropertySelectorWildcard
        var address = Self.address(selector, scope: isWild ? kAudioObjectPropertyScopeWildcard : kAudioObjectPropertyScopeGlobal)
        if isWild { address.mElement = kAudioObjectPropertyElementWildcard }
        // Functions, not blocks: Swift wraps a block anew each time, and Core Audio would not find the one to remove.
        if isOn {
            AudioObjectAddPropertyListener(object, &address, Self.changed, pointer)
        } else {
            AudioObjectRemovePropertyListener(object, &address, Self.changed, pointer)
        }
    }

    // MARK: - Reading

    private static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func objects() -> [AudioObjectID]? {
        var address = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return nil }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func value<T: FixedWidthInteger>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> T? {
        var address = address(selector, scope: scope), value: T = 0, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func bundleID(_ object: AudioObjectID) -> String? {
        var address = address(kAudioProcessPropertyBundleID), size = UInt32(MemoryLayout<CFString?>.size)
        var name: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        let text = name.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }

    private static func bundleIDOfParent(_ pid: pid_t) -> String? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_ppid > 1 else { return nil }
        return NSRunningApplication(processIdentifier: pid_t(info.pbsi_ppid))?.bundleIdentifier
    }
}
