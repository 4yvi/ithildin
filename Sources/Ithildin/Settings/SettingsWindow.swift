import AppKit
import IthildinKit
import NotchCore
import SwiftUI

final class SettingsWindow: GlassWindow {
    /// The notes under the titles need this width, the list of the pages this height.
    init(size: CGSize) { super.init(size: size, minSize: CGSize(width: 854, height: 470)) }
}

/// Opens the window and takes it down again: a closed one keeps no memory and no clock.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 904, height: 590)

    let model: SettingsModel
    let clock = PreviewClock()
    let about: AboutWindowController
    private(set) var window: SettingsWindow?
    /// Where the owner has left it.
    private var place: CGRect?
    private let dock: DockPresence?

    init(model: SettingsModel, dock: DockPresence? = nil) {
        self.model = model
        self.dock = dock
        about = AboutWindowController(dock: dock)
        super.init()
        model.askForFolder = { [weak self] in self?.askForFolder($0) }
        model.openPage = { NSWorkspace.shared.open($0) }
    }

    @objc func showFromMenu() { show() }
    @objc func showAbout() { about.show(model.lang) }

    func show(_ section: SettingsSection? = nil) {
        if let section { model.open(section) }
        model.windowOpened()
        let window = window ?? makeWindow()
        self.window = window
        window.comeForward()
        visibilityChanged()
    }

    func languageChanged(_ lang: Lang) {
        window?.title = Phrase.settings(lang)
        about.languageChanged(lang)
        MainMenu.install(lang, settings: self)
    }

    private func makeWindow() -> SettingsWindow {
        let window = SettingsWindow(size: Self.size)
        window.title = Phrase.settings(model.lang)
        window.delegate = self
        window.dock = dock
        window.fill(SettingsView(model: model, window: window.actions).environment(\.previewClock, clock))
        window.settle(at: place, size: Self.size)
        return window
    }

    private func askForFolder(_ answer: @escaping (String) -> Void) {
        guard let window else { return }
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
        panel.prompt = Phrase.choose(model.lang)
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { answer(url.path) }
        }
    }

    // MARK: - Window

    private func visibilityChanged() {
        clock.isAwake = window.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
        if !clock.isAwake { model.windowLeft() }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { visibilityChanged() }

    func windowDidBecomeKey(_ notification: Notification) { model.windowOpened() }

    func windowDidResignKey(_ notification: Notification) { model.windowLeft() }

    func windowDidMiniaturize(_ notification: Notification) {
        visibilityChanged()
        model.endTrial()
    }

    func windowWillClose(_ notification: Notification) {
        place = window?.restingFrame
        clock.isAwake = false
        model.endTrial()
        window?.contentView = nil
        window = nil
    }
}
