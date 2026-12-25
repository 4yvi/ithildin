import CoreGraphics
import IthildinKit

/// Fills and wipes level rectangles right in the memory of a picture. Nearly all of the light is made of them, and
/// Core Graphics spends far more time on getting ready than on painting something this small.
struct PixelCanvas {
    let base: UnsafeMutableRawPointer
    let bytesPerRow, width, height: Int
    /// Pixels per point.
    let scale: Double
    /// The place of the first pixel, in points.
    let origin: CGPoint

    /// Lays a colour over what is there. Pixels on the edge get their share of it.
    func fill(_ rect: CGRect, _ color: RGBA, alpha: Double) {
        let left = max(0, (rect.minX - origin.x) * scale), right = min(Double(width), (rect.maxX - origin.x) * scale)
        let top = max(0, (rect.minY - origin.y) * scale), bottom = min(Double(height), (rect.maxY - origin.y) * scale)
        if left >= right || top >= bottom { return }
        let firstX = Int(left), lastX = Int((right - 0.001).rounded(.up)), firstY = Int(top), lastY = Int((bottom - 0.001).rounded(.up))
        // Whole pixels in the middle, a part of one at each end.
        let innerX = Int((left - 0.001).rounded(.up)), innerEnd = max(innerX, Int(right + 0.001))
        // The parts of the first and of the last pixel of a row that are covered.
        let start = firstX < innerX ? min(right, Double(firstX + 1)) - left : 0
        let finish = innerEnd < lastX && (innerEnd != firstX || firstX >= innerX) ? right - max(left, Double(innerEnd)) : 0
        var ink = Ink(color, 0), startInk = ink, finishInk = ink, inkCover = 0.0
        for y in firstY..<max(firstY, lastY) {
            let cover = min(bottom, Double(y + 1)) - max(top, Double(y))
            // The same for all rows but the outer ones.
            if cover != inkCover {
                let strength = alpha * color.a * cover
                ink = Ink(color, strength)
                startInk = Ink(color, strength * start)
                finishInk = Ink(color, strength * finish)
                inkCover = cover
            }
            let row = base.advanced(by: y * bytesPerRow)
            blend(row, from: innerX, to: innerEnd, ink)
            if start > 0 { blend(row, from: firstX, to: firstX + 1, startInk) }
            if finish > 0 { blend(row, from: innerEnd, to: innerEnd + 1, finishInk) }
        }
    }

    /// Whole columns of whole pixels back to nothing.
    func wipe(_ rect: CGRect) {
        let left = max(0, Int(((rect.minX - origin.x) * scale).rounded(.down))), right = min(width, Int(((rect.maxX - origin.x) * scale).rounded(.up)))
        let top = max(0, Int(((rect.minY - origin.y) * scale).rounded(.down))), bottom = min(height, Int(((rect.maxY - origin.y) * scale).rounded(.up)))
        if left >= right || top >= bottom { return }
        for y in top..<bottom {
            base.advanced(by: y * bytesPerRow + left * 4).initializeMemory(as: UInt8.self, repeating: 0, count: (right - left) * 4)
        }
    }

    /// A colour ready to be laid over pixels: blue, green, red, alpha, multiplied by alpha already.
    private struct Ink {
        let pixel: SIMD4<UInt16>
        /// How much of the pixel below stays: 0…256, so that a shift does for a division.
        let rest: UInt16

        init(_ color: RGBA, _ alpha: Double) {
            let alpha = max(0, min(1, alpha)), strength = alpha * 255
            func part(_ value: Double) -> UInt16 { UInt16(value * strength + 0.5) }
            pixel = SIMD4(part(color.b), part(color.g), part(color.r), part(1))
            rest = UInt16(256 - Int((alpha * 256).rounded()))
        }
    }

    @inline(__always)
    private func blend(_ row: UnsafeMutableRawPointer, from: Int, to: Int, _ ink: Ink) {
        let pixel = ink.pixel, rest = ink.rest
        let four = SIMD16<UInt16>(lowHalf: SIMD8(lowHalf: pixel, highHalf: pixel), highHalf: SIMD8(lowHalf: pixel, highHalf: pixel))
        var x = from
        while x + 4 <= to {
            let place = row.advanced(by: x * 4)
            let below = SIMD16<UInt16>(truncatingIfNeeded: place.loadUnaligned(as: SIMD16<UInt8>.self))
            let sum = (four &+ ((below &* rest) &>> 8)).clamped(lowerBound: SIMD16(repeating: 0), upperBound: SIMD16(repeating: 255))
            place.storeBytes(of: SIMD16<UInt8>(truncatingIfNeeded: sum), as: SIMD16<UInt8>.self)
            x += 4
        }
        while x < to {
            let place = row.advanced(by: x * 4)
            let below = SIMD4<UInt16>(truncatingIfNeeded: place.loadUnaligned(as: SIMD4<UInt8>.self))
            let sum = (pixel &+ ((below &* rest) &>> 8)).clamped(lowerBound: SIMD4(repeating: 0), upperBound: SIMD4(repeating: 255))
            place.storeBytes(of: SIMD4<UInt8>(truncatingIfNeeded: sum), as: SIMD4<UInt8>.self)
            x += 1
        }
    }
}
