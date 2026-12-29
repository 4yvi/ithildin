import AppKit
import IthildinKit
import NotchCore
import RecorderCore
import SwiftUI

/// The shortcuts of the menu reach the text wherever the focus is.
final class ReaderWindow: GlassWindow {
    private(set) weak var text: ReaderTextView?
    var onCopyAll: () -> Void = {}
    var canCopyAll: () -> Bool = { false }

    init(size: CGSize) { super.init(size: size, minSize: CGSize(width: 480, height: 360)) }

    func received(_ text: ReaderTextView) {
        self.text = text
        makeFirstResponder(text)
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copyAll): canCopyAll()
        case #selector(copy(_:)), #selector(selectAll), #selector(performTextFinderAction): text?.validateUserInterfaceItem(item) ?? false
        default: super.validateMenuItem(item)
        }
    }

    @objc func copyAll(_ sender: Any?) { onCopyAll() }
    @objc func copy(_ sender: Any?) { text?.copy(sender) }
    override func selectAll(_ sender: Any?) { text?.selectAll(sender) }

    override func performTextFinderAction(_ sender: Any?) {
        guard let text else { return }
        makeFirstResponder(text)
        text.performTextFinderAction(sender)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
    }
}

/// One window for all recordings: the next one takes the place of the last. It opens only by a click.
@MainActor
final class ReaderWindowController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 760, height: 640)
    private static let key = "reader.frame"

    let model: ReaderModel
    private(set) var window: ReaderWindow?
    /// Where the owner has left it.
    private var place: CGRect?
    /// Keeps the place between the starts. Nil for a demo.
    private let defaults: UserDefaults?
    private let dock: DockPresence?

    init(model: ReaderModel, defaults: UserDefaults? = nil, dock: DockPresence? = nil) {
        self.model = model
        self.dock = dock
        self.defaults = defaults
        place = defaults?.string(forKey: Self.key).map(NSRectFromString).flatMap { $0.width >= 480 && $0.height >= 360 ? $0 : nil }
    }

    func show(_ text: RecordingText, of id: String, by model: SpeechModel? = nil) {
        self.model.open(text, of: id, by: model)
        let window = window ?? makeWindow()
        window.title = self.model.title
        window.comeForward()
    }

    /// The recorder or the settings have changed.
    func refresh() {
        guard let window else { return }
        model.refresh()
        window.title = model.title
    }

    /// Not on the screen yet.
    func makeWindow() -> ReaderWindow {
        let window = ReaderWindow(size: Self.size)
        self.window = window
        window.delegate = self
        window.dock = dock
        window.onCopyAll = { [weak model] in model?.copyAll() }
        window.canCopyAll = { [weak model] in model?.canCopy ?? false }
        window.fill(ReaderView(model: model, window: window.actions))
        window.settle(at: place, size: Self.size)
        return window
    }

    /// Also when the app quits with the window open.
    func remember() {
        guard let window else { return }
        let frame = window.restingFrame
        place = frame
        defaults?.set(NSStringFromRect(frame), forKey: Self.key)
    }

    // The files may have changed while the owner was in the Finder. A window that has just opened is reading them already.
    func windowDidBecomeKey(_ notification: Notification) { if !model.isLoading { model.reload() } }
    func windowDidEndLiveResize(_ notification: Notification) { remember() }
    // Before it is seen it is only being put in its place.
    func windowDidMove(_ notification: Notification) { if window?.isVisible == true { remember() } }

    func windowWillClose(_ notification: Notification) {
        remember()
        model.close()
        window?.contentView = nil
        window = nil
    }
}
