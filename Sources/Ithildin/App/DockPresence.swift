import AppKit

/// Decides alone whether the app has a place in the Dock and among the programs of Cmd+Tab: it has one while a window is
/// open, so that there is a way back to it. A window put away into the Dock is open too. The notch does not count.
@MainActor
final class DockPresence {
    private let setPolicy: (NSApplication.ActivationPolicy) -> Void
    /// The last used one at the end.
    private var windows: [GlassWindow] = []
    /// The program that gets the keyboard back.
    private var previous: NSRunningApplication?
    private var watch: (any NSObjectProtocol)?

    init(setPolicy: @escaping (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }) { self.setPolicy = setPolicy }

    var lastWindow: GlassWindow? { windows.last }

    /// Before the window comes to the front: only a program of the Dock may have the menu bar.
    func opened(_ window: GlassWindow) {
        if windows.isEmpty {
            setPolicy(.regular)
            watchOthers()
        }
        windows.removeAll { $0 === window }
        windows.append(window)
    }

    func used(_ window: GlassWindow) {
        if windows.contains(where: { $0 === window }) { opened(window) }
    }

    func closed(_ window: GlassWindow) {
        guard windows.contains(where: { $0 === window }) else { return }
        windows.removeAll { $0 === window }
        guard windows.isEmpty else { return }
        if let watch { NSWorkspace.shared.notificationCenter.removeObserver(watch) }
        watch = nil
        // First the keyboard, then the place: without windows the system would leave the keyboard with nobody.
        if NSApp.isActive, let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(from: .current)
        }
        previous = nil
        setPolicy(.accessory)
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
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previous = front }
    }
}
