import AppKit
import NotchCore

/// A sign in the menu bar for a Mac without a notch, or with a closed lid. It is there only while something is being recorded.
@MainActor
final class RecordingItem: NSObject {
    private let model: IslandModel
    private let onSettings: () -> Void
    private var item: NSStatusItem?
    private var timer: Timer?

    init(model: IslandModel, onSettings: @escaping () -> Void) {
        self.model = model
        self.onSettings = onSettings
    }

    /// When the recording has begun. Nil: nothing is being recorded.
    private var since: Date? {
        switch model.services.recorder.phase {
        case .recording(let since), .askingStop(let since): since
        default: nil
        }
    }

    func isNeeded(hasNotch: Bool) -> Bool { !hasNotch && since != nil }

    func update(hasNotch: Bool) {
        guard isNeeded(hasNotch: hasNotch) else {
            timer?.invalidate()
            timer = nil
            item.map(NSStatusBar.system.removeStatusItem)
            item = nil
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        item?.menu = makeMenu()
        draw()
    }

    private func draw() {
        guard let button = item?.button else { return }
        let now = model.services.states.now
        button.attributedTitle = title(at: now)
        button.setAccessibilityLabel(words(at: now))
    }

    private func words(at now: Date) -> String {
        let seconds = since.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
        return Formatters(model.settings.language).recording(seconds)
    }

    /// A red dot and the time.
    func title(at now: Date) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let title = NSMutableAttributedString(string: "● ", attributes: [.font: font, .foregroundColor: NSColor.systemRed])
        let time = words(at: now).split(separator: " ").last.map(String.init) ?? ""
        title.append(NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        return title
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu(), lang = model.settings.language, isAsking = if case .askingStop = model.services.recorder.phase { true } else { false }
        let items = [(Phrase.stopRecording, #selector(stop))] + (isAsking ? [(.keepRecording, #selector(keep))] : []) + [(.settings, #selector(settings))]
        if let trouble = model.services.recorder.recordingTrouble { menu.addItem(withTitle: trouble(lang), action: nil, keyEquivalent: "") }
        for (title, action) in items {
            menu.addItem(withTitle: title(lang), action: action, keyEquivalent: "").target = self
        }
        return menu
    }

    @objc private func stop() { model.services.recorder.stop() }
    @objc private func keep() { model.services.recorder.keepRecording() }
    @objc private func settings() { onSettings() }
}
