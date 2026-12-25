import AppKit
import NotchCore

/// What is inside the open notch. The island asks for the height, gives the width and shows the view under the strip.
@MainActor
protocol IslandPanel: AnyObject {
    var view: NSView { get }
    /// Called on every change of the states and of the mode, and every second while something counts time.
    func update(_ presentation: Presentation, visible: [StateID])
    /// The height the content needs at a width, without the strip. What does not fit into `limit` is scrolled.
    func height(mode: NotchMode, width: Double, limit: Double) -> Double
}
