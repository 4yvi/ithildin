import CoreGraphics
import Foundation
import IthildinKit
import PixelCore
import Testing
@testable import Ithildin

/// The film and the flag in the button take over from each other, so the pictures have to be the same.
@MainActor
@Test func theFilmBeginsAndEndsWithTheFlagInTheButton() throws {
    let scale = 2.0, old = try #require(MenuFlag("DE")), burst = try #require(FlagBurst(from: old, to: "US"))
    func bytes(_ image: CGImage) throws -> [UInt8] {
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeRawBufferPointer(start: try #require(context.data), count: image.width * image.height * 4))
    }
    let side = MenuFlag.box + 2 * PixelImages.margin(MenuFlag.box)
    let place = CGRect(
        x: (FlagBurst.width - side) / 2 * scale, y: (FlagBurst.height - side) / 2 * scale, width: side * scale, height: side * scale
    )
    for (code, part) in [("DE", 0.0), ("US", 1)] {
        let images = PixelImages.strip(.init(flag: code, size: MenuFlag.box, color: Palette.white, scale: scale)).images
        #expect(images.count == 8)
        for (tick, image) in images.enumerated() {
            let picture = try #require(BurstFilm.image(burst.squares(at: part, tick: tick), scale: scale)?.cropping(to: place))
            #expect(try bytes(picture) == bytes(image), "\(code) at \(tick)")
        }
    }
}
