import AppKit

/// Decides alone whether the app has a place in the Dock and among the programs of Cmd+Tab: it has one while a window is
/// open, so that there is a way back to it. A window put away into the Dock is open too. The notch does not count.
@MainActor
final class DockPresence {
    private let setPolicy: (NSApplication.ActivationPolicy) -> Void
    /// The last used one at the end.
    private var windows: [any DockWindow] = []
    /// The program that gets the keyboard back.
    private var previous: NSRunningApplication?
    private var watch: (any NSObjectProtocol)?

    init(setPolicy: @escaping (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }) { self.setPolicy = setPolicy }

    var lastWindow: (any DockWindow)? { windows.last }

    /// Before the window comes to the front: only a program of the Dock may have the menu bar. True for the first window:
    /// the system needs a turn of the run loop to give the place, and whoever becomes active before that may be left with
    /// the menu of another program.
    @discardableResult
    func opened(_ window: any DockWindow) -> Bool {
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
    func whenReady(for window: any DockWindow, _ show: @escaping () -> Void) {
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

    /// False when there is none.
    func bringLastForward() -> Bool {
        guard let last = windows.last else { return false }
        last.comeForward()
        return true
    }

    func used(_ window: any DockWindow) {
        if windows.contains(where: { $0 === window }) { opened(window) }
    }

    func closed(_ window: any DockWindow) {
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

/// A window that `DockPresence` counts. It tells when it is used and when it closes. The methods of the extension cannot be
/// overridden.
protocol DockWindow: NSWindow {
    /// Nil for a window that leaves the Dock alone.
    var dock: DockPresence? { get }
}

extension DockWindow {
    /// The Window menu and the menu of the icon in the Dock leave out windows without a title bar unless they are told.
    func listInMenu() { NSApp.changeWindowsItem(self, title: title, filename: false) }

    func comeForward() {
        let isFirst = dock?.opened(self) == true
        listInMenu()
        if isMiniaturized { deminiaturize(nil) }
        guard isFirst, let dock else { return appear(activates: true) }
        if !NSApp.isActive { appear(activates: false) }
        dock.whenReady(for: self) { [weak self] in self?.appear(activates: true) }
    }

    private func appear(activates: Bool) {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if activates { NSApp.activate() }
        makeKeyAndOrderFront(nil)
        // Another copy may have called, then the system does not let this one become the active program.
        orderFrontRegardless()
    }
}
