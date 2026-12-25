import AppKit
import NotchCore

/// What is inside the open notch. The island asks for the height, gives the width and shows the view under the strip.
@MainActor
protocol IslandPanel: AnyObject {
    var view: NSView { get }
    /// Called before the panel opens and on every change of the states.
    func update(mode: NotchMode, visible: [StateID])
    /// The height the content needs at a width, without the strip.
    func height(mode: NotchMode, width: Double) -> Double
}

/// An empty panel of the usual size.
@MainActor
final class EmptyPanel: IslandPanel {
    let view = NSView()

    func update(mode: NotchMode, visible: [StateID]) {}

    func height(mode: NotchMode, width: Double) -> Double { mode == .card ? 117 : 380 }
}
