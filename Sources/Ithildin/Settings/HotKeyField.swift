import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// Shows a shortcut and takes another one: a click, and then the keys. Escape leaves it as it was.
struct HotKeyField: View {
    /// Whose shortcut it is.
    var name: String
    var hotKey: HotKey?
    var lang: Lang
    /// It waits for the keys. No shortcut must work meanwhile.
    var isRecording: Bool
    var record: (Bool) -> Void
    /// These keys belong to the programs.
    var refuse: () -> Void
    var set: (HotKey) -> Void

    var body: some View {
        let title = isRecording ? Phrase.hotKeyPress(lang) : hotKey?.title ?? Phrase.hotKeyNone(lang)
        Press(name: name, value: title) { record(!isRecording) } label: {
            Line(title).fixedSize()
                .foregroundStyle(hotKey == nil || isRecording ? Look.dim : Look.text)
                .padding(.horizontal, 12).frame(minWidth: 96).frame(height: 30)
                .modifier(Bordered(border: isRecording ? Look.text : Look.line))
        }
        .background { if isRecording { KeyCatcher(onKey: take, onLeave: { record(false) }) } }
        .onDisappear { record(false) }
    }

    private func take(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if event.keyCode == 53 && flags.isEmpty { return record(false) }
        guard let new = HotKey(keyCode: Int(event.keyCode), flags: flags) else {
            NSSound.beep()
            return refuse()
        }
        set(new)
    }
}

/// Takes the keyboard while a shortcut is recorded, also those keys that belong to the menu.
private struct KeyCatcher: NSViewRepresentable {
    var onKey: (NSEvent) -> Void
    var onLeave: () -> Void

    final class View: NSView {
        var onKey: (NSEvent) -> Void = { _ in }
        var onLeave: () -> Void = {}

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let self { window?.makeFirstResponder(self) } }
        }

        override func keyDown(with event: NSEvent) { onKey(event) }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.type == .keyDown, window?.firstResponder === self else { return false }
            onKey(event)
            return true
        }

        override func resignFirstResponder() -> Bool {
            let leave = onLeave
            DispatchQueue.main.async { leave() }
            return true
        }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) { (view.onKey, view.onLeave) = (onKey, onLeave) }
}
