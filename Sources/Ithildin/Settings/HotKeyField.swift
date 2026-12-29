import AppKit
import HintCore
import IthildinKit
import NotchCore
import SwiftUI

/// Shows a shortcut and takes another one: a click, and then the keys. Escape leaves it as it was.
struct HotKeyField: View {
    var hotKey: HotKey?
    var lang: Lang
    /// The old shortcut must not work meanwhile.
    var isRecording: (Bool) -> Void
    /// These keys belong to the programs.
    var refuse: () -> Void
    var set: (HotKey) -> Void
    @State private var records = false

    var body: some View {
        let title = records ? Phrase.hotKeyPress(lang) : hotKey?.title ?? Phrase.hotKeyNone(lang)
        Press(name: Phrase.hotKey(lang), value: title) { record(!records) } label: {
            Line(title).fixedSize()
                .foregroundStyle(hotKey == nil || records ? Look.dim : Look.text)
                .padding(.horizontal, 12).frame(minWidth: 96).frame(height: 30)
                .modifier(Bordered(border: records ? Look.text : Look.line))
        }
        .background { if records { KeyCatcher(onKey: take, onLeave: { record(false) }) } }
        .onDisappear { record(false) }
    }

    private func record(_ isOn: Bool) {
        if isOn == records { return }
        records = isOn
        isRecording(isOn)
    }

    private func take(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if event.keyCode == 53 && flags.isEmpty { return record(false) }
        guard let new = HotKey(keyCode: Int(event.keyCode), flags: flags) else {
            NSSound.beep()
            return refuse()
        }
        record(false)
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
