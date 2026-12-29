import CoreGraphics
import IthildinKit
import PixelCore

/// The pictures of a `FlagBurst`, painted ahead. Belongs to no thread: the main one has better things to do.
enum BurstFilm {
    /// Pictures per second.
    static let rate = 60.0

    /// `start` is when the film begins, in the time of the layers: the flag has to wave in step with the one at rest.
    /// Nothing when the task has been cancelled meanwhile.
    @concurrent
    static func images(_ burst: FlagBurst, start: Double, scale: Double) async -> [CGImage] {
        let count = Int((FlagBurst.duration * rate).rounded())
        var images: [CGImage] = []
        for index in 0..<count {
            if Task.isCancelled { return [] }
            let tick = MenuFlag.tick(at: start + Double(index) / rate)
            guard let image = image(burst.squares(at: Double(index) / Double(count - 1), tick: tick), scale: scale) else { return [] }
            images.append(image)
        }
        return images
    }

    static func image(_ squares: [FlagBurst.Square], scale: Double) -> CGImage? {
        guard let size = PixelSize(CGSize(width: FlagBurst.width, height: FlagBurst.height), scale: scale),
              let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                  data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.translateBy(x: 0, y: Double(size.height))
        context.scaleBy(x: 1, y: -1)
        // On whole pixels, like the flag at rest in `PixelImages`.
        func snap(_ value: Double) -> Double { (value + 0.5 + 1e-9).rounded(.down) }
        for square in squares {
            let side = square.size * scale
            let left = (FlagBurst.width / 2 + square.x) * scale - side / 2, top = (FlagBurst.height / 2 + square.y) * scale - side / 2
            // Pixels of a whole flag touch each other on any screen, smaller ones must not flicker on their way.
            let isFull = square.size == MenuFlag.unit
            let width = isFull ? snap(left + side) - snap(left) : max(1, snap(side)), height = isFull ? snap(top + side) - snap(top) : width
            context.setFillColor(red: square.color.r, green: square.color.g, blue: square.color.b, alpha: square.color.a * square.opacity)
            context.fill(CGRect(x: snap(left), y: snap(top), width: width, height: height))
        }
        return context.makeImage()
    }
}
