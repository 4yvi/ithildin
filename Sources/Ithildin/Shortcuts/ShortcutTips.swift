import AppKit
import NotchCore
import SwiftUI

/// "⌃⌥R" for everything that has a shortcut.
struct ShortcutTips: Equatable {
    var keys: [ShortcutAction: HotKey] = [:]
    /// Of several buttons of a kind the very one the shortcut would press now.
    var buttons: [StateAction: ShortcutAction] = [:]

    func key(of action: StateAction) -> HotKey? { (buttons[action] ?? action.shortcut).flatMap { keys[$0] } }
}

private extension StateAction {
    /// When there is never more than one such button.
    var shortcut: ShortcutAction? {
        switch self {
        case .record, .stopRecording: .record
        case .keepRecording: .keep
        case .notNow: .decline
        case .dismissCutOff: .cutOff
        case .later: .later
        case .alreadyHere: .here
        case .allow: .allow
        case .deny: .deny
        case .always, .openHost, .openSummary, .openTranscript, .openVersion, .transcribe, .openLink, .askForCalendarAccess: nil
        }
    }
}

extension EnvironmentValues {
    @Entry var shortcutTips = ShortcutTips()
}

extension View {
    /// What the pointer finds out about a button. Without a title and a shortcut there is nothing to say.
    func tip(_ title: String? = nil, of action: ShortcutAction) -> some View { modifier(ShortcutTip(title: title) { $0.keys[action] }) }
    func tip(button action: StateAction) -> some View { modifier(ShortcutTip { $0.key(of: action) }) }
}

private struct ShortcutTip: ViewModifier {
    var title: String?
    var key: (ShortcutTips) -> HotKey?
    @Environment(\.shortcutTips) private var tips

    func body(content: Content) -> some View { content.help([title, key(tips)?.title].compactMap(\.self).joined(separator: " ")) }
}

extension NSMenu {
    /// Writes the shortcuts at the right edge, as text only: they are registered already, and a menu that is open must not take
    /// the keys a second time.
    @MainActor
    func write(_ shortcuts: [(item: NSMenuItem, key: HotKey?)]) {
        let font = NSFont.menuFont(ofSize: 0)
        func width(_ text: String) -> Double { (text as NSString).size(withAttributes: [.font: font]).width }
        let keys = shortcuts.compactMap { one in one.key.map { (item: one.item, text: $0.title) } }
        let edge = (items.map { width($0.title) }.max() ?? 0) + 28 + (keys.map { width($0.text) }.max() ?? 0)
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: edge.rounded(.up))]
        for one in keys {
            // The title becomes the whole line, with the tab and the signs. VoiceOver reads only the words.
            one.item.setAccessibilityLabel(one.item.title)
            one.item.attributedTitle = NSAttributedString(string: one.item.title + "\t" + one.text, attributes: [.font: font, .paragraphStyle: style])
        }
    }
}
