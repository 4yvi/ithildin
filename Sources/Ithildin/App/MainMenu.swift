import AppKit
import IthildinKit
import NotchCore

/// It is seen while a window is open. Its shortcuts are those of the fields of the settings, of a text and of the windows.
@MainActor
enum MainMenu {
    private static var lang: Lang?

    /// Does nothing when the menu speaks the language already.
    static func install(_ lang: Lang, settings: SettingsWindowController) {
        if lang == self.lang { return }
        self.lang = lang
        let menu = make(lang, settings: settings)
        NSApp.mainMenu = menu
        // The system lists the open windows there, and takes them along from the menu before.
        NSApp.windowsMenu = menu.items.last?.submenu
    }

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
        func search(_ phrase: Phrase, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = item(phrase, #selector(NSResponder.performTextFinderAction), key, modifiers)
            item.tag = action.rawValue
            return item
        }
        let open = item(.settings, #selector(SettingsWindowController.showFromMenu), ",")
        let about = item(.about, #selector(SettingsWindowController.showAbout), "")
        (open.target, about.target) = (settings, settings)
        add("Ithildin", [
            about, .separator(), open, .separator(),
            item(.hideApp, #selector(NSApplication.hide), "h"),
            item(.hideOthers, #selector(NSApplication.hideOtherApplications), "h", [.command, .option]),
            item(.showAll, #selector(NSApplication.unhideAllApplications), ""), .separator(),
            item(.quit, #selector(NSApplication.terminate), "q")
        ])
        add(Phrase.edit(lang), [
            item(.undo, Selector(("undo:")), "z"), item(.redo, Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item(.cut, #selector(NSText.cut), "x"), item(.copy, #selector(NSText.copy(_:)), "c"),
            item(.copyAll, #selector(ReaderWindow.copyAll), "c", [.command, .shift]),
            item(.paste, #selector(NSText.paste), "v"), item(.selectAll, #selector(NSText.selectAll), "a"), .separator(),
            search(.find, .showFindInterface, "f"), search(.findNext, .nextMatch, "g"),
            search(.findPrevious, .previousMatch, "g", [.command, .shift])
        ])
        add(Phrase.window(lang), [
            item(.closeWindow, #selector(NSWindow.performClose), "w"), item(.minimize, #selector(NSWindow.performMiniaturize), "m"),
            item(.zoomWindow, #selector(NSWindow.performZoom), ""), .separator(),
            item(.allToFront, #selector(NSApplication.arrangeInFront), "")
        ])
        return menu
    }
}
