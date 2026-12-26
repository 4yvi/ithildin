import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// A window without a frame of the system, so that its corners are exactly those of the design.
final class SettingsWindow: NSWindow {
    let keyboard = KeyboardFocus()

    init(size: CGSize) {
        super.init(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        // The notes under the titles need this width.
        minSize = CGSize(width: 790, height: 400)
        appearance = NSAppearance(named: .darkAqua)
        autorecalculatesKeyViewLoop = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Without a title bar the system has no buttons to press.
    override func performClose(_ sender: Any?) { close() }
    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        [#selector(performClose), #selector(performMiniaturize)].contains(item.action) || super.validateMenuItem(item)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown: if keyboard.isVisible { keyboard.isVisible = false }
        case .keyDown: if event.keyCode == 48 && !keyboard.isVisible { keyboard.isVisible = true }
        default: break
        }
        super.sendEvent(event)
    }
}

/// Smoked Liquid Glass, as under the panels of Narsil.
private final class GlassBackdrop: NSGlassEffectView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        style = .clear
        cornerRadius = Look.windowRadius
        tintColor = NSColor(srgbRed: Look.tint.r, green: Look.tint.g, blue: Look.tint.b, alpha: Look.tint.a)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

/// Opens the window and takes it down again: a closed one keeps no memory and no clock.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 840, height: 590)

    let model: SettingsModel
    let clock = PreviewClock()
    private(set) var window: SettingsWindow?
    /// Where the owner has left it.
    private var place: CGRect?

    init(model: SettingsModel) {
        self.model = model
        super.init()
        model.askForFolder = { [weak self] in self?.askForFolder($0) }
    }

    @objc func showFromMenu() { show() }

    func show(_ section: SettingsSection? = nil) {
        if let section { model.open(section) }
        model.windowOpened()
        let window = window ?? makeWindow()
        self.window = window
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Another copy may have called, then the system does not let this one become the active program.
        window.orderFrontRegardless()
        visibilityChanged()
    }

    func languageChanged(_ lang: Lang) {
        window?.title = Phrase.settings(lang)
        NSApp.mainMenu = MainMenu.make(lang, settings: self)
    }

    private func makeWindow() -> SettingsWindow {
        let window = SettingsWindow(size: Self.size)
        window.title = Phrase.settings(model.lang)
        window.delegate = self
        let actions = WindowActions(
            close: { [weak window] in window?.close() }, minimize: { [weak window] in window?.miniaturize(nil) },
            zoom: { [weak window] in window?.zoom(nil) }
        )
        let hosting = NSHostingView(
            rootView: SettingsView(model: model, window: actions).environment(\.previewClock, clock).environment(window.keyboard)
        )
        hosting.sizingOptions = []
        let content = NSView(frame: CGRect(origin: .zero, size: Self.size))
        for view in [GlassBackdrop(frame: content.bounds), hosting] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        window.contentView = content
        if let place {
            window.setFrame(Self.reachable(place, on: NSScreen.screens.map(\.visibleFrame)), display: false)
        } else if let screen = NSScreen.main {
            // Low enough for the notch to be seen above it.
            let area = screen.visibleFrame, height = min(Self.size.height, area.height)
            window.setFrame(CGRect(
                x: (area.midX - Self.size.width / 2).rounded(), y: (area.minY + (area.height - height) * 0.3).rounded(),
                width: Self.size.width, height: height
            ), display: false)
        }
        return window
    }

    /// The screen the window was on may be gone. Enough of its upper edge has to be in reach to move it by hand.
    /// `areas`: the main one first.
    nonisolated static func reachable(_ frame: CGRect, on areas: [CGRect]) -> CGRect {
        let edge = CGRect(x: frame.minX, y: frame.maxY - 40, width: frame.width, height: 40)
        let isSeen = areas.contains { area in
            let seen = area.intersection(edge)
            return seen.width >= min(200, frame.width) && seen.height >= 20
        }
        guard !isSeen, let area = areas.first else { return frame }
        let width = min(frame.width, area.width), height = min(frame.height, area.height)
        return CGRect(
            x: (area.midX - width / 2).rounded(), y: (area.minY + (area.height - height) * 0.3).rounded(), width: width, height: height
        )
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
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { visibilityChanged() }

    func windowDidBecomeKey(_ notification: Notification) { model.windowOpened() }

    func windowDidMiniaturize(_ notification: Notification) {
        visibilityChanged()
        model.endTrial()
    }

    func windowWillClose(_ notification: Notification) {
        place = window?.frame
        clock.isAwake = false
        model.endTrial()
        window?.contentView = nil
        window = nil
    }
}
