import IthildinKit
import NotchCore
import SwiftUI

/// Every action that can have a shortcut, with what it does.
struct ShortcutsPage: View {
    var model: SettingsModel

    private var lang: Lang { model.lang }

    var body: some View {
        let shortcuts = model.settings.shortcuts, active = shortcuts.active
        PageTitle(title: .shortcuts, note: .shortcutsNote, lang: lang)
        TextButton(Phrase.usualShortcuts(lang)) { model.restoreShortcuts() }.disabled(shortcuts == ShortcutSettings())
        ForEach(ShortcutAction.Group.allCases, id: \.self) { group in
            Heading(group.title(lang))
            Rows {
                ForEach(group.actions, id: \.self) { row($0, active[$0]) }
            }
        }
    }

    private func row(_ action: ShortcutAction, _ key: HotKey?) -> some View {
        let title = action.title(lang)
        return Row(title, note: action.note(lang), warning: model.shortcutProblem(action)?.text(lang)) {
            if key != nil {
                TextButton(Phrase.remove(lang), name: Phrase.remove(lang) + ", " + title) { model.setShortcut(nil, for: action) }
            }
            HotKeyField(
                name: Phrase.hotKey(lang) + ", " + title, hotKey: key, lang: lang, isRecording: model.takenFor == action,
                record: { if $0 { model.beginShortcut(action) } else { model.endShortcut(action) } }, refuse: { model.refuseShortcut(for: action) }
            ) { model.setShortcut($0, for: action) }
        }
    }
}
