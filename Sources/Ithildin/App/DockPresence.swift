import AppKit

/// Decides alone whether the app has a place in the Dock and among the programs of Cmd+Tab: it has one while a window is
/// open, so that there is a way back to it. A window put away into the Dock is open too. The notch does not count.
@MainActor
final class DockPresence {
    private let setPolicy: (NSApplication.ActivationPolicy) -> Void
    /// The last used one at the end.
    private var windows: [NSWindow] = []
    /// The program that gets the keyboard back.
    private var previous: NSRunningApplication?
    private var watch, aboutWatch: (any NSObjectProtocol)?

    init(setPolicy: @escaping (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }) { self.setPolicy = setPolicy }

    var lastWindow: NSWindow? { windows.last }

    /// Before the window comes to the front: only a program of the Dock may have the menu bar. True for the first window:
    /// the system needs a turn of the run loop to give the place, and whoever becomes active before that may be left with
    /// the menu of another program.
    @discardableResult
    func opened(_ window: NSWindow) -> Bool {
        let isFirst = windows.isEmpty
        if isFirst {
            // An active program gets its place later, in `whenReady`.
            if !NSApp.isActive { setPolicy(.regular) }
            watchOthers()
        }
        windows.removeAll { $0 === window }
        windows.append(window)
        return isFirst
    }

    /// Calls when becoming active brings the menu bar along. A program that is active already, as after a start from the
    /// Finder, would keep the menu of the one before. It has to stop being active first, and that works only while it has
    /// no place in the Dock.
    func whenReady(for window: NSWindow, _ show: @escaping () -> Void) {
        let isOpen = { [weak self] in self?.windows.contains { $0 === window } == true }
        guard NSApp.isActive else { return DispatchQueue.main.async { if isOpen() { show() } } }
        giveKeyboardBack()
        Task {
            // A few hundredths of a second. Whatever happens, the window comes.
            for _ in 0..<30 where NSApp.isActive { try? await Task.sleep(for: .milliseconds(10)) }
            guard isOpen() else { return }
            setPolicy(.regular)
            try? await Task.sleep(for: .milliseconds(10))
            if isOpen() { show() }
        }
    }

    /// The window of the system about the app, a window like the others.
    func showAbout() {
        let before = NSApp.windows.filter(\.isVisible)
        NSApp.orderFrontStandardAboutPanel(nil)
        guard let about = NSApp.windows.first(where: { $0.isVisible && !before.contains($0) }) else { return }
        opened(about)
        aboutWatch.map(NotificationCenter.default.removeObserver)
        aboutWatch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: about, queue: .main) { [weak self, weak about] _ in
            MainActor.assumeIsolated { about.map { self?.closed($0) } ?? () }
        }
    }

    /// False when there is none.
    func bringLastForward() -> Bool {
        guard let last = windows.last else { return false }
        if let window = last as? GlassWindow {
            window.comeForward()
        } else {
            NSApp.activate()
            last.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func used(_ window: NSWindow) {
        if windows.contains(where: { $0 === window }) { opened(window) }
    }

    func closed(_ window: NSWindow) {
        guard windows.contains(where: { $0 === window }) else { return }
        windows.removeAll { $0 === window }
        guard windows.isEmpty else { return }
        if let watch { NSWorkspace.shared.notificationCenter.removeObserver(watch) }
        watch = nil
        // First the keyboard, then the place: without windows the system would leave the keyboard with nobody.
        if NSApp.isActive { giveKeyboardBack() }
        previous = nil
        setPolicy(.accessory)
    }

    private func giveKeyboardBack() {
        if let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(from: .current)
        } else {
            // The system chooses the next one. The notch cannot be hidden.
            NSApp.hide(nil)
        }
    }

    private func watchOthers() {
        rememberOther()
        watch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rememberOther() }
        }
    }

    private func rememberOther() {
        // Without a place in the Dock this one may be in front, but the menu bar still belongs to the one before.
        let others = [NSWorkspace.shared.frontmostApplication, NSWorkspace.shared.menuBarOwningApplication].compactMap(\.self)
        if let other = others.first(where: { $0 != .current }) { previous = other }
    }
}
