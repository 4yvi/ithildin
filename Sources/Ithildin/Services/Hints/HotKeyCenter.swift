import AppKit
import Carbon.HIToolbox
import HintCore

/// One shortcut that works in every program. The system tells about it, nothing is watched and no access is needed.
@MainActor
final class HotKeyCenter {
    var onPress: () -> Void = {}
    /// While the owner records another one, the old one must reach the field.
    var isPaused = false { didSet { if isPaused != oldValue { register() } } }
    private(set) var hotKey: HotKey?
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    private static let signature: OSType = 0x4974_6864

    /// False when another program has it.
    @discardableResult
    func set(_ new: HotKey?) -> Bool {
        if new == hotKey && (registered != nil || new == nil) { return true }
        hotKey = new
        return register()
    }

    @discardableResult
    private func register() -> Bool {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        guard let hotKey, !isPaused else { return true }
        guard let code = UInt32(exactly: hotKey.code), let mods = UInt32(exactly: hotKey.mods) else { return false }
        listen()
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        return RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &registered) == noErr
    }

    /// The handler stays for as long as the app runs, and so does this object.
    private func listen() {
        if handler != nil { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, center in
            guard let center else { return OSStatus(eventNotHandledErr) }
            let address = UInt(bitPattern: center)
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<HotKeyCenter>.fromOpaque(pointer).takeUnretainedValue().onPress()
            }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func stop() {
        if let registered { UnregisterEventHotKey(registered) }
        if let handler { RemoveEventHandler(handler) }
        (registered, handler, hotKey) = (nil, nil, nil)
    }
}

extension HotKey {
    private struct Sign {
        var flag: NSEvent.ModifierFlags
        var carbon: Int
        var text: String
    }

    private static let signs = [
        Sign(flag: .control, carbon: controlKey, text: "⌃"), Sign(flag: .option, carbon: optionKey, text: "⌥"),
        Sign(flag: .shift, carbon: shiftKey, text: "⇧"), Sign(flag: .command, carbon: cmdKey, text: "⌘")
    ]
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16,
        kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]
    private static let named: [Int: String] = [
        kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"
    ]

    /// Nil when it would take something away from every program: a letter, or a command such as ⌘C. A shortcut needs ⌃ or ⌥.
    /// F1 to F20 do without, and ⌘ is enough for the keys that write nothing.
    init?(keyCode: Int, flags: NSEvent.ModifierFlags) {
        let isEnough = Self.functionKeys.contains(keyCode) || !flags.isDisjoint(with: [.control, .option])
        guard isEnough || flags.contains(.command) && Self.named[keyCode] != nil else { return nil }
        self.init(code: keyCode, mods: Self.signs.reduce(0) { flags.contains($1.flag) ? $0 | $1.carbon : $0 })
    }

    /// "⌃⌥H", with the letters of the Latin layout: they are what is printed on the keys.
    var title: String {
        Self.signs.map { mods & $0.carbon == 0 ? "" : $0.text }.joined() + key
    }

    private var key: String {
        if let index = Self.functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        if let name = Self.named[code] { return name }
        guard let keyCode = UInt16(exactly: code), let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, letters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, letters.count, &length, &letters
            )
        }
        return status == noErr && length > 0 ? String(utf16CodeUnits: letters, count: length).uppercased() : "\(code)"
    }
}
