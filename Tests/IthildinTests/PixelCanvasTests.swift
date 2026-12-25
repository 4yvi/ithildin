import CoreGraphics
import Foundation
import IthildinKit
import LightCore
import Testing
@testable import Ithildin

/// The same rectangles through our own loop and through Core Graphics.
@Test func canvasPaintsLikeCoreGraphics() throws {
    let rects: [(CGRect, RGBA, Double)] = [
        (CGRect(x: 1, y: 1, width: 20, height: 5), Palette.claude, 1), (CGRect(x: 3.3, y: 2.2, width: 11.4, height: 6.3), Palette.blue, 0.4),
        (CGRect(x: 10.1, y: 0.2, width: 0.3, height: 9), Palette.white, 0.8), (CGRect(x: -5, y: 8, width: 60, height: 20), Palette.teal, 0.17),
        (CGRect(x: 7.25, y: 4.75, width: 0.5, height: 0.5), Palette.red, 1), (CGRect(x: 50, y: 50, width: 5, height: 5), Palette.red, 1)
    ]
    func picture(_ paint: (CGContext, PixelCanvas) -> Void) throws -> [UInt8] {
        let context = try #require(CGContext(
            data: nil, width: 60, height: 30, bitsPerComponent: 8, bytesPerRow: 240, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )), base = try #require(context.data)
        context.translateBy(x: 0, y: 30)
        context.scaleBy(x: 2, y: -2)
        paint(context, PixelCanvas(base: base, bytesPerRow: 240, width: 60, height: 30, scale: 2, origin: .zero))
        return Array(UnsafeRawBufferPointer(start: base, count: 240 * 30))
    }
    let theirs = try picture { context, _ in
        for (rect, color, alpha) in rects {
            context.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: alpha)
            context.fill(rect)
        }
    }
    let ours = try picture { _, canvas in for (rect, color, alpha) in rects { canvas.fill(rect, color, alpha: alpha) } }
    let worst = zip(ours, theirs).map { abs(Int($0) - Int($1)) }.max() ?? 0
    #expect(worst <= 4, "\(worst) of 255")
    #expect(ours.contains { $0 != 0 })

    let wiped = try picture { _, canvas in
        for (rect, color, alpha) in rects { canvas.fill(rect, color, alpha: alpha) }
        canvas.wipe(CGRect(x: 0, y: 0, width: 30, height: 15))
    }
    #expect(wiped.allSatisfy { $0 == 0 })
}
