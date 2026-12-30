import AppKit
import CoreMedia
import HintCore
import NotchCore
import ScreenCaptureKit

/// Whether macOS really leaves the cards out when the screen is captured. Shows the real window with one made-up card for a
/// moment, over an ordinary window of one loud colour, and captures only that place in two ways. No picture is kept. It has
/// to be started by `open`: what is started in a terminal has the permissions of the terminal.
@MainActor
enum CaptureProbeCommand {
    nonisolated static let name = "--capture-probe"
    static let usage = "open -n Ithildin.app --args \(name) <file>"

    /// What one way of capturing has seen.
    struct Sight: Encodable, Equatable {
        /// The ordinary window. If not even that is there, the picture says nothing about the card.
        var ordinary: Bool
        var card: Bool?
    }

    private struct Report: Encodable {
        var macOS = ProcessInfo.processInfo.operatingSystemVersionString
        var access = "allowed"
        var screenshot, stream: Sight?
        var errors: [String] = []
    }

    private struct Problem: LocalizedError { var errorDescription: String? }

    /// Four bytes for each pixel: blue, green, red and one more.
    struct Picture: Sendable {
        var bytes: [UInt8], width: Int, height: Int
    }

    static func run(to path: String) async throws {
        var report = Report()
        // Nothing is asked.
        if CGPreflightScreenCaptureAccess() { await look(&report) } else { report.access = "not allowed" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(report) + Data("\n".utf8)).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    private static func look(_ report: inout Report) async {
        var scene = DemoWorld.Scene()
        (scene.hints, scene.states, scene.isFrozen) = (.answer, [.rec, .hint], true)
        let world = DemoWorld(scene)
        world.isRussian = false
        guard let screen = NSScreen.screens.first(where: { NotchMetrics($0) != nil }) ?? NSScreen.screens.first,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return report.errors.append("no screen") }
        let model = IslandModel(services: world.services, settings: DemoWorld.settings)
        let stack = HintStackController(model: model, metrics: { NotchMetrics(screen) ?? .menuBar }, stillness: true)
        stack.update()
        defer { stack.close() }
        guard let window = stack.window else { return report.errors.append("no card") }

        let area = CGRect(x: window.frame.minX - 80, y: window.frame.minY - 60, width: window.frame.width + 80, height: window.frame.height + 60).integral
        let ordinary = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ordinary.floatOverMenuBar()
        ordinary.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        ordinary.ignoresMouseEvents = true
        ordinary.orderFrontRegardless()
        window.orderFrontRegardless()
        defer { ordinary.close() }
        // They have to be on the screen first.
        try? await Task.sleep(for: .milliseconds(700))

        // From the top left corner, as pictures are counted. The edge of a card is round and has a shadow.
        let card = CGRect(x: window.frame.minX - area.minX, y: area.maxY - window.frame.maxY, width: window.frame.width, height: window.frame.height).insetBy(dx: 16, dy: 16)
        let settings = SCStreamConfiguration()
        settings.sourceRect = CGRect(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
        (settings.width, settings.height) = (Int(area.width), Int(area.height))
        (settings.pixelFormat, settings.colorSpaceName, settings.showsCursor) = (kCVPixelFormatType_32BGRA, CGColorSpace.sRGB, false)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == number }) else { throw Problem(errorDescription: "no display") }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            do {
                report.screenshot = sight(of: try picture(of: await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)), card: card)
            } catch { report.errors.append("screenshot: \(error.localizedDescription)") }
            do { report.stream = sight(of: try await FirstFrame().take(filter, settings), card: card) } catch { report.errors.append("stream: \(error.localizedDescription)") }
        } catch { report.errors.append(error.localizedDescription) }
    }

    /// Where the card is, there is either itself or the loud colour behind it.
    nonisolated static func sight(of picture: Picture, card: CGRect) -> Sight {
        var loud = 0, around = 0, other = 0, inside = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let at = (y * picture.width + x) * 4, isLoud = picture.bytes[at] > 200 && picture.bytes[at + 1] < 90 && picture.bytes[at + 2] > 200
                if card.contains(CGPoint(x: x, y: y)) {
                    inside += 1
                    if !isLoud { other += 1 }
                } else if !card.insetBy(dx: -40, dy: -40).contains(CGPoint(x: x, y: y)) {
                    around += 1
                    if isLoud { loud += 1 }
                }
            }
        }
        let isThere = around > 0 && loud * 2 > around
        return Sight(ordinary: isThere, card: isThere && inside > 0 ? other * 10 > inside : nil)
    }

    private static func picture(of image: CGImage) throws -> Picture {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { place in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: place.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        if !isDrawn { throw Problem(errorDescription: "no picture") }
        return Picture(bytes: bytes, width: image.width, height: image.height)
    }

    /// The first whole frame of a stream, which is how calls share a screen.
    private final class FirstFrame: NSObject, SCStreamOutput, @unchecked Sendable {
        private let queue = DispatchQueue(label: "ithildin.capture-probe")
        private let frames = AsyncStream.makeStream(of: Picture.self)

        @MainActor func take(_ filter: SCContentFilter, _ settings: SCStreamConfiguration) async throws -> Picture {
            let stream = SCStream(filter: filter, configuration: settings, delegate: nil)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
            queue.asyncAfter(deadline: .now() + 3) { self.frames.continuation.finish() }
            var first: Picture?
            for await frame in frames.stream {
                first = frame
                break
            }
            try? await stream.stopCapture()
            guard let first else { throw Problem(errorDescription: "no frame") }
            return first
        }

        func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
            let notes = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
            guard type == .screen, notes?[.status] as? Int == SCFrameStatus.complete.rawValue, let pixels = sample.imageBuffer else { return }
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
            let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels), row = CVPixelBufferGetBytesPerRow(pixels)
            var bytes: [UInt8] = []
            for y in 0..<height { bytes += UnsafeRawBufferPointer(start: base + y * row, count: width * 4) }
            frames.continuation.yield(Picture(bytes: bytes, width: width, height: height))
        }
    }
}
