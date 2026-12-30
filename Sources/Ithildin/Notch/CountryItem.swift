import AppKit
import CountryCore
import IthildinKit
import NotchCore
import PixelCore

/// The flag of the country in the menu bar, for as long as the app runs.
@MainActor
final class CountryItem: NSObject, NSMenuDelegate {
    private struct Shown: Equatable {
        var face: CountrySign.Face
        var isStill: Bool
    }

    private let model: IslandModel
    private let onSettings: () -> Void
    /// Whether nothing may move.
    private let isStill: () -> Bool
    /// Whether the button can be seen, and with it the effect.
    private let isSeen: (FlagView) -> Bool
    private let makeItem: () -> NSStatusItem?
    private let patience: Double
    let view = FlagView()
    private(set) var sign = CountrySign()
    private(set) var label: String?
    private var item: NSStatusItem?
    private var shown: Shown?
    private var timer: Timer?
    /// From painting the film to closing its window.
    private var effect: Task<Void, Never>?
    private var window: BurstWindow?
    /// What the effect shows while it is on.
    private(set) var change: CountrySign.Change?

    private static let width = MenuFlag.box + 8
    /// Time to paint the film, in seconds. It takes a small part of it.
    private static let lead = 0.15

    /// `patience`: for so many seconds a lost country keeps its flag. The tests have no menu bar.
    init(
        model: IslandModel, patience: Double = 2.5, isStill: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        isSeen: @escaping (FlagView) -> Bool = { $0.window?.occlusionState.contains(.visible) == true },
        makeItem: @escaping () -> NSStatusItem? = { NSStatusBar.system.statusItem(withLength: CountryItem.width) },
        onSettings: @escaping () -> Void
    ) {
        self.model = model
        self.patience = patience
        self.isStill = isStill
        self.isSeen = isSeen
        self.makeItem = makeItem
        self.onSettings = onSettings
        super.init()
        view.onScale = { [weak self] in self?.settle() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Not before the app has begun to show it.
                if self?.shown != nil { self?.update() }
            }
        }
    }

    var isNeeded: Bool {
        model.settings.showsFlagInMenuBar && model.settings.enabledParts.contains(.flag) && model.services.country.isReady
    }

    /// Called after every change of anything, so it touches only what has become different.
    func update() {
        guard isNeeded else { return takeAway() }
        if item == nil { appear() }
        let isStill = isStill()
        // The real country, not one that is tried in the settings.
        let change = sign.update(model.services.country.state, canPlay: !isStill && isSeen(view))
        wait()
        if words != label {
            label = words
            item?.button?.setAccessibilityLabel(words)
        }
        let new = Shown(face: sign.face, isStill: isStill)
        if new == shown { return }
        shown = new
        if let change { play(change) } else { settle() }
    }

    private func appear() {
        guard let item = makeItem(), let button = item.button else { return }
        item.autosaveName = "country"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        view.frame = button.bounds
        button.addSubview(view)
        self.item = item
    }

    private func takeAway() {
        if shown == nil { return }
        stopEffect()
        timer?.invalidate()
        timer = nil
        view.show(nil)
        view.removeFromSuperview()
        item.map(NSStatusBar.system.removeStatusItem)
        (item, shown, label, sign) = (nil, nil, nil, CountrySign())
    }

    /// One look when the time is over, no clock.
    private func wait() {
        if !sign.isWaiting {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: patience, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.timer = nil
                    self?.sign.giveUp()
                    self?.update()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    // MARK: - Looks

    /// Shows what is on now, without an effect.
    private func settle() {
        stopEffect()
        if let shown { draw(shown.face, isStill: shown.isStill) }
    }

    private func draw(_ face: CountrySign.Face, isStill: Bool) {
        var code: String?, letters = ""
        switch face {
        case .flag(let flag): code = flag
        case .letters(let text): letters = text
        case .blank: break
        }
        view.show(code.map { FlagView.Look(code: $0, isStill: isStill) })
        guard let button = item?.button else { return }
        button.image = face == .blank ? Self.blank : nil
        button.imagePosition = letters.isEmpty ? .imageOnly : .noImage
        button.attributedTitle = NSAttributedString(string: letters, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
    }

    /// How strong the grey flag is.
    private nonisolated static let greyness = 0.45

    /// What the system makes of the grey flag. The film has to do it by itself.
    private static func grey(isDark: Bool) -> RGBA { RGBA(hex: isDark ? 0xffffff : 0x000000, alpha: greyness) }

    /// The system gives it the colour of the menu bar.
    static let blank: NSImage? = {
        let frame = MenuFlag(grey: grey(isDark: false)).frame(tick: 0), unit = MenuFlag.unit
        let image = NSImage(size: CGSize(width: frame.viewBox.width * unit, height: frame.viewBox.height * unit), flipped: true) { _ in
            NSColor.black.withAlphaComponent(greyness).setFill()
            for rect in frame.rects { NSRect(x: rect.x * unit, y: rect.y * unit, width: rect.w * unit, height: rect.h * unit).fill(using: .copy) }
            return true
        }
        image.isTemplate = true
        return image
    }()

    // MARK: - A new country

    private func play(_ change: CountrySign.Change) {
        stopEffect()
        // One effect may interrupt another: it goes on from the flag that was on its way.
        draw(change.old.map { .flag($0) } ?? .blank, isStill: false)
        let isDark = item?.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let old = change.old.flatMap { MenuFlag($0) } ?? MenuFlag(grey: Self.grey(isDark: isDark))
        guard let burst = FlagBurst(from: old, to: change.new) else { return settle() }
        self.change = change
        let scale = view.scale, start = CACurrentMediaTime() + Self.lead
        effect = Task { [weak self] in
            let images = await BurstFilm.images(burst, start: start, scale: scale)
            if Task.isCancelled { return }
            self?.open(images, of: change.new, start: start, scale: scale)
            try? await Task.sleep(for: .seconds(max(0, start + FlagBurst.duration - CACurrentMediaTime())))
            if !Task.isCancelled { self?.settle() }
        }
    }

    private func open(_ images: [CGImage], of code: String, start: Double, scale: Double) {
        guard let middle = view.middle, let screen = view.window?.screen,
              let window = BurstWindow(images, start: start, middle: middle, screen: screen.frame, scale: scale)
        else { return settle() }
        window.orderFrontRegardless()
        self.window = window
        let begins = max(start, CACurrentMediaTime()) + 0.03, ends = start + FlagBurst.duration * (FlagBurst.isWhole.after + 0.06)
        view.handOver(to: FlagView.Look(code: code, isStill: false), hidden: begins...max(begins, ends))
        item?.button?.image = nil
    }

    private func stopEffect() {
        effect?.cancel()
        window?.end()
        (effect, window, change) = (nil, nil, nil)
        view.endHandOver()
    }

    // MARK: - Menu

    private var words: String {
        let lang = model.settings.language
        return switch sign.face {
        case .flag(let code), .letters(let code): Formatters(lang).country(code)
        case .blank: model.services.country.state == .offline ? Phrase.noConnection(lang) : Phrase.checkingCountry(lang)
        }
    }

    /// Filled when it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let lang = model.settings.language
        menu.removeAllItems()
        func tell(_ text: String) { menu.addItem(withTitle: text, action: nil, keyEquivalent: "") }
        switch model.services.country.state {
        case .known(let code, let ip, _, _):
            tell(Formatters(lang).country(code))
            tell(ip)
        case .offline: tell(Phrase.noConnection(lang))
        case .unknown: tell(Phrase.checkingCountry(lang))
        }
        menu.addItem(.separator())
        let item = menu.addItem(withTitle: Phrase.settings(lang), action: #selector(settings), keyEquivalent: "")
        item.target = self
        menu.write([(item, model.settings.shortcuts[.settings])])
    }

    @objc private func settings() { onSettings() }
}
