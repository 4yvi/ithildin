import AppKit
import IthildinKit
import NotchCore

/// Nobody sees the menu of an app without a place in the Dock, but its shortcuts work: copying and pasting in the fields
/// of the settings, closing the window.
@MainActor
enum MainMenu {
    static func make(_ lang: Lang, settings: SettingsWindowController) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let submenu = NSMenu(title: title), item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            items.forEach(submenu.addItem)
            item.submenu = submenu
            menu.addItem(item)
        }
        func item(_ phrase: Phrase, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: phrase(lang), action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        let open = item(.settings, #selector(SettingsWindowController.showFromMenu), ",")
        open.target = settings
        add("Ithildin", [open, item(.quit, #selector(NSApplication.terminate), "q")])
        add(Phrase.edit(lang), [
            item(.undo, Selector(("undo:")), "z"), item(.redo, Selector(("redo:")), "z", [.command, .shift]),
            item(.cut, #selector(NSText.cut), "x"), item(.copy, #selector(NSText.copy(_:)), "c"),
            item(.paste, #selector(NSText.paste), "v"), item(.selectAll, #selector(NSText.selectAll), "a")
        ])
        add(Phrase.window(lang), [
            item(.closeSettings, #selector(NSWindow.performClose), "w"), item(.minimize, #selector(NSWindow.performMiniaturize), "m")
        ])
        return menu
    }
}
