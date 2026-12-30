import AppKit
import Carbon.HIToolbox
import IthildinKit
import NotchCore

/// "Ithd"
private let signature: OSType = 0x4974_6864

/// How a shortcut gets to the system and back. Tests bring their own.
@MainActor
struct HotKeyRegistrar {
    /// Nil when it is not free.
    var register: (HotKey, UInt32) -> EventHotKeyRef?
    var unregister: (EventHotKeyRef) -> Void

    static let system = HotKeyRegistrar(register: { key, number in
        guard let code = UInt32(exactly: key.code), let mods = UInt32(exactly: key.mods) else { return nil }
        let id = EventHotKeyID(signature: signature, id: number)
        var found: EventHotKeyRef?
        // Only the wish to have it alone is refused when another program has it alone. Granted, it is given back: it would
        // silence programs that share theirs.
        guard RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &found) == noErr, let found else {
            return nil
        }
        UnregisterEventHotKey(found)
        var shared: EventHotKeyRef?
        return RegisterEventHotKey(code, mods, id, GetApplicationEventTarget(), 0, &shared) == noErr ? shared : nil
    }, unregister: { UnregisterEventHotKey($0) })
}

/// The shortcuts that work in every program. The system tells about them, nothing is watched and no access is needed.
@MainActor
final class HotKeyCenter {
    var onPress: (ShortcutAction) -> Void = { _ in }
    /// While the owner records another one, all of them must reach the field.
    var isPaused = false { didSet { if isPaused != oldValue { register() } } }
    /// Those the system has not given.
    private(set) var refused: Set<ShortcutAction> = []
    private var wanted: [ShortcutAction: HotKey] = [:]
    private var registered: [ShortcutAction: (key: HotKey, ref: EventHotKeyRef)] = [:]
    private var handler: EventHandlerRef?
    private let registrar: HotKeyRegistrar

    init(registrar: HotKeyRegistrar = .system) { self.registrar = registrar }

    /// Only what is different is told to the system. What it has refused before is tried again.
    func set(_ new: [ShortcutAction: HotKey]) {
        wanted = new
        register()
    }

    func tryAgain() { if !refused.isEmpty { register() } }

    /// Whether another program has it for itself alone. One that shares it cannot be found out.
    func isFree(_ key: HotKey) -> Bool {
        if registered.values.contains(where: { $0.key == key }) { return true }
        guard let ref = registrar.register(key, 0) else { return false }
        registrar.unregister(ref)
        return true
    }

    private func register() {
        let wanted = isPaused ? [:] : wanted
        // First the old ones: a key may go from one action to another.
        for (action, old) in registered where wanted[action] != old.key {
            registrar.unregister(old.ref)
            registered[action] = nil
        }
        if isPaused { return }
        refused = []
        for (number, action) in ShortcutAction.allCases.enumerated() where registered[action] == nil {
            guard let key = wanted[action] else { continue }
            if let ref = registrar.register(key, UInt32(number + 1)) { registered[action] = (key, ref) } else { refused.insert(action) }
        }
    }

    func pressed(_ number: UInt32) {
        let all = ShortcutAction.allCases
        guard number > 0, number <= all.count else { return }
        let action = all[Int(number) - 1]
        // It may have been on its way while it was taken back.
        if registered[action] != nil { onPress(action) }
    }

    /// The handler stays for as long as the app runs, and so does this object. The system calls it once for a press, however
    /// long the keys are held.
    func listen() {
        if handler != nil { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, center in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard let center, status == noErr, id.signature == signature else { return OSStatus(eventNotHandledErr) }
            let address = UInt(bitPattern: center), number = id.id
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<HotKeyCenter>.fromOpaque(pointer).takeUnretainedValue().pressed(number)
            }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func stop() {
        set([:])
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

/// The shortcuts of macOS itself, as System Settings > Keyboard has them.
enum SystemShortcuts {
    /// Those that are switched on.
    static func enabled() -> Set<HotKey> {
        var found: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&found) == noErr, let list = found?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(list.compactMap { one in
            guard one[kHISymbolicHotKeyEnabled] as? Bool == true, let code = one[kHISymbolicHotKeyCode] as? Int,
                  let mods = one[kHISymbolicHotKeyModifiers] as? Int else { return nil }
            return key(code: code, mods: mods)
        })
    }

    /// Nil for one with 🌐: that is another key. The arrows and the keys above the digits always say that they have it.
    static func key(code: Int, mods: Int) -> HotKey? {
        let globe = Int(kEventKeyModifierFnMask)
        if code == 0xffff || mods & globe != 0 && !HotKey.hasGlobe(code) { return nil }
        return HotKey(code: code, mods: mods & ~globe)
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
    private static let named: [Int: String] = [
        kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"
    ]

    fileprivate static func hasGlobe(_ code: Int) -> Bool {
        functionKeys.contains(code) || [
            kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Help
        ].contains(code)
    }

    /// Nil when no shortcut may have these keys.
    init?(keyCode: Int, flags: NSEvent.ModifierFlags) {
        self.init(code: keyCode, mods: Self.signs.reduce(0) { flags.contains($1.flag) ? $0 | $1.carbon : $0 })
        if !isPossible { return nil }
    }

    /// "⌃⌥H", with the letters of the Latin layout: they are what is printed on the keys.
    var title: String {
        Self.signs.map { mods & $0.carbon == 0 ? "" : $0.text }.joined() + key
    }

    private static let words: [String: (en: String, ru: String)] = [
        "␣": ("Space", "пробел"), "↩": ("Return", "Return"), "⇥": ("Tab", "Tab"), "⌫": ("Delete", "Delete"), "⌦": ("Forward Delete", "Forward Delete"),
        "⎋": ("Escape", "Escape"), "←": ("Left Arrow", "стрелка влево"), "→": ("Right Arrow", "стрелка вправо"), "↑": ("Up Arrow", "стрелка вверх"),
        "↓": ("Down Arrow", "стрелка вниз"), "↖": ("Home", "Home"), "↘": ("End", "End"), "⇞": ("Page Up", "Page Up"), "⇟": ("Page Down", "Page Down"),
        ",": ("Comma", "запятая"), ".": ("Period", "точка"), "[": ("Left Bracket", "левая скобка"), "]": ("Right Bracket", "правая скобка"),
        ";": ("Semicolon", "точка с запятой"), "'": ("Apostrophe", "апостроф"), "/": ("Slash", "косая черта"), "\\": ("Backslash", "обратная косая черта"),
        "-": ("Minus", "минус"), "=": ("Equals", "равно"), "`": ("Grave Accent", "обратный апостроф")
    ]

    /// "Control Option H" for VoiceOver, which reads the signs in its own way or not at all.
    func spoken(_ lang: Lang) -> String {
        let names = [(controlKey, "Control"), (optionKey, "Option"), (shiftKey, "Shift"), (cmdKey, "Command")]
        let word = Self.words[key].map { lang == .ru ? $0.ru : $0.en } ?? key
        return (names.filter { mods & $0.0 != 0 }.map(\.1) + [word]).joined(separator: " ")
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
