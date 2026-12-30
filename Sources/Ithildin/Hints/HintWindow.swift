import AppKit

/// Holds the cards at the edge of the screen. It never takes the keyboard: whoever is writing goes on.
@MainActor
final class HintWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatOverMenuBar()
        hasShadow = true
        // Whoever sees the screen of the owner need not see his cards. That is a wish: macOS and the programs that capture the
        // screen may do otherwise, see `CaptureProbeCommand`.
        sharingType = .none
        becomesKeyOnlyIfNeeded = true
        contentView = HintStackView()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Counts from the top, so the cards stay in their places while the window gets longer or shorter.
final class HintStackView: NSView {
    override var isFlipped: Bool { true }
}
