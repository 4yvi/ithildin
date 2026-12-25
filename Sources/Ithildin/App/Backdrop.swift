import AppKit
import ImageIO
import IthildinKit

/// What lies behind the notch in a picture.
enum Backdrop {
    /// A file from outside. Its size is read before its pixels are: a small file may hold a huge picture.
    static func picture(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Double, let height = about[kCGImagePropertyPixelHeight] as? Double,
              PixelSize(CGSize(width: width, height: height), scale: 1) != nil
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func draw(_ name: String, in context: CGContext, size: CGSize) -> Bool {
        func color(_ hex: UInt32) -> CGColor {
            let color = RGBA(hex: hex)
            return CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        }
        func gradient(_ stops: [(Double, UInt32)], to end: CGPoint) {
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { color($0.1) } as CFArray,
                locations: stops.map { CGFloat($0.0) }
            )
            guard let gradient else { return }
            context.drawLinearGradient(gradient, start: .zero, end: end, options: [.drawsAfterEndLocation])
        }
        switch name {
        case "none": return true
        case "black": context.setFillColor(color(0x000000))
        case "dark":
            gradient([(0, 0x0a1626), (1, 0x24405a)], to: CGPoint(x: 0, y: 800))
            return true
        case "light":
            gradient([(0, 0xbfe3ee), (1, 0xf8e6c8)], to: CGPoint(x: 0, y: 800))
            return true
        case "color":
            gradient(
                [(0, 0xe58aa0), (0.45, 0x8e5bb0), (0.72, 0x5a55c0), (1, 0x4f86bb)],
                to: CGPoint(x: size.width * 0.9, y: size.width * 0.5)
            )
            let u = size.width / 1440
            for (x, y, r, hex) in [(20.0, 330.0, 215.0, 0xe9bb57), (560, 60, 150, 0xe6dcec), (1230, -60, 215, 0x5ab6d6)] {
                context.setFillColor(color(UInt32(hex)))
                context.fillEllipse(in: CGRect(x: (x - r) * u, y: (y - r) * u, width: 2 * r * u, height: 2 * r * u))
            }
            return true
        default:
            if let own = RGBA(hexString: name) {
                context.setFillColor(CGColor(srgbRed: own.r, green: own.g, blue: own.b, alpha: 1))
            } else {
                guard let image = picture(name) else { return false }
                let height = size.width * Double(image.height) / Double(image.width)
                context.saveGState()
                context.translateBy(x: 0, y: height)
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: height))
                context.restoreGState()
                return true
            }
        }
        context.fill(CGRect(origin: .zero, size: size))
        return true
    }
}
