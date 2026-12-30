import AppKit

/// Finds the screen with the notch and tells when it changes, comes or goes, or when a program fills it.
@MainActor
final class ScreenTracker {
    private(set) var metrics: NotchMetrics?
    private(set) var isFullScreen = false
    /// The display is off, there is nobody to shine for.
    private(set) var isAsleep = false
    var onChange: () -> Void = {}
    /// The display is on again.
    var onWake: () -> Void = {}

    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var recheck: Task<Void, Never>?

    init() {
        metrics = Self.findNotch()
        isFullScreen = Self.isCovered(metrics)
        observe(.default, NSApplication.didChangeScreenParametersNotification)
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification)
        observe(workspace, NSWorkspace.didActivateApplicationNotification)
        observe(workspace, NSWorkspace.didWakeNotification)
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.sleepChanged(true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.sleepChanged(false) }
    }

    /// For the tests: a screen that never changes.
    init(fixed metrics: NotchMetrics?, isFullScreen: Bool = false) { (self.metrics, self.isFullScreen) = (metrics, isFullScreen) }

    func stop() {
        recheck?.cancel()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ react: @escaping @MainActor @Sendable (ScreenTracker) -> Void = { $0.changed() }
    ) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { react(self) } }
        }))
    }

    func sleepChanged(_ isAsleep: Bool) {
        self.isAsleep = isAsleep
        onChange()
        if !isAsleep { onWake() }
    }

    private func changed() {
        refresh()
        // The menu bar leaves a moment after the space has changed.
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.refresh() }
        }
    }

    private func refresh() {
        let found = Self.findNotch(), covered = Self.isCovered(found)
        if found == metrics && covered == isFullScreen { return }
        metrics = found
        isFullScreen = covered
        onChange()
    }

    private static func findNotch() -> NotchMetrics? { NSScreen.screens.lazy.compactMap(NotchMetrics.init).first }

    /// A window as wide as the screen while the menu bar is away. A menu bar that hides by itself is always away, then
    /// the missing desktop tells a full-screen program from a large window. Reads only the places of windows, which
    /// needs no permission.
    private static func isCovered(_ metrics: NotchMetrics?) -> Bool {
        guard let metrics, let main = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Window lists count from the top of the first screen, AppKit from its bottom.
        let top = main.frame.maxY - metrics.screenFrame.maxY
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        var hasMenuBar = false, hasCover = false, hasDesktop = false
        for info in list {
            guard let level = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.minX == metrics.screenFrame.minX, rect.width == metrics.screenFrame.width else { continue }
            if level == menuLevel && rect.minY == top { hasMenuBar = true }
            if level <= desktopLevel { hasDesktop = true }
            if level == 0 && rect.minY <= top + metrics.barHeight + 1
                && rect.maxY >= top + metrics.screenFrame.height - 1 { hasCover = true }
        }
        let hidesByItself = UserDefaults.standard.bool(forKey: "_HIHideMenuBar")
        return hasCover && !hasMenuBar && !(hidesByItself && hasDesktop)
    }
}
