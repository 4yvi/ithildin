import AppKit
import SwiftUI
import Testing
@testable import Ithildin

/// Pixels fly only to a bar that asks for them, only while it is seen, and never with reduced motion.
@MainActor
@Test func pixelsFlyOnlyWhereTheyAreWanted() {
    _ = NSApplication.shared
    func pixels(_ progress: Double, isGathering: Bool = true, isStill: Bool = false, isHidden: Bool = false) -> [CALayer] {
        let bar = Blocks(progress: progress, count: 24, color: .red, isGathering: isGathering).environment(\.forcedStillness, isStill)
        let view = NSHostingView(rootView: bar), size = CGSize(width: 200, height: 40)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        // As the panel does when it closes.
        view.isHidden = isHidden
        func find(_ view: NSView) -> [CALayer] { (view as? GatheringPixels.View)?.pixels ?? view.subviews.flatMap(find) }
        return find(view)
    }
    let flying = pixels(0.5)
    #expect(flying.count == 16 && flying.allSatisfy { $0.animationKeys()?.count == 2 })
    #expect(pixels(1).isEmpty && pixels(0.5, isStill: true).isEmpty && pixels(0.5, isHidden: true).isEmpty)
    #expect(pixels(0.5, isGathering: false).isEmpty)
}
