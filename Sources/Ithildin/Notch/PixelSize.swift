import CoreGraphics

/// The size of a picture in pixels. Everything that takes memory for one asks here first: a mistyped number has to end
/// in a refusal and not in gigabytes.
struct PixelSize: Equatable {
    /// More than the widest screen of a Mac.
    static let limit = 8192.0

    let width, height: Int

    /// Nil when a side is empty, not a number or longer than the limit.
    init?(_ size: CGSize, scale: Double) {
        // Compared as fractions: turning a huge one into a whole number would crash.
        let width = (size.width * scale).rounded(.up), height = (size.height * scale).rounded(.up)
        guard (1...Self.limit).contains(width), (1...Self.limit).contains(height) else { return nil }
        self.width = Int(width)
        self.height = Int(height)
    }
}
