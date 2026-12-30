import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// The shortcuts the plates beside the buttons tell of.
struct ShortcutTips: Equatable {
    var lang = Lang.en
    var keys: [ShortcutAction: HotKey] = [:]
    /// Of several buttons of a kind the very one the shortcut would press now, and those of the recording if it would.
    var buttons: [StateAction: ShortcutAction] = [:]

    func shortcut(of action: StateAction) -> ShortcutAction? { buttons[action] ?? action.shortcut }
}

private extension StateAction {
    /// When there is never more than one such button, and it is there only while the shortcut works.
    var shortcut: ShortcutAction? {
        switch self {
        case .keepRecording: .keep
        case .dismissCutOff: .cutOff
        case .later: .later
        case .alreadyHere: .here
        case .allow: .allow
        case .deny: .deny
        case .record, .stopRecording, .notNow, .always, .openHost, .openSummary, .openTranscript, .openVersion, .transcribe, .openLink, .askForCalendarAccess: nil
        }
    }
}

extension EnvironmentValues {
    @Entry var shortcutTips = ShortcutTips()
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
