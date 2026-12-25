import CoreGraphics
import Testing
@testable import Ithildin

/// Only numbers here, nothing is painted.
@Test func picturesHaveALimit() {
    #expect(PixelSize(CGSize(width: 4096, height: 100), scale: 2).map { [$0.width, $0.height] } == [8192, 200])
    #expect(PixelSize(CGSize(width: 4096.5, height: 100), scale: 2) == nil)
    #expect(PixelSize(CGSize(width: 100, height: 8193), scale: 1) == nil)
    #expect(PixelSize(CGSize(width: 100_000, height: 100), scale: 100) == nil)
    for side in [0, -5, .infinity, .nan, 1e300] { #expect(PixelSize(CGSize(width: side, height: 100), scale: 2) == nil) }
}

@Test func optionsRefuseAPictureThatIsTooLarge() throws {
    func options(_ width: String, _ height: String, _ scale: String) throws -> LaunchOptions {
        try LaunchOptions(arguments: ["--snapshot", "x.png", "--screen", width, "--height", height, "--scale", scale])
    }
    #expect(try options("4096", "4096", "2").screenWidth == 4096)
    // Each number is allowed by itself, together they are too much.
    #expect(throws: LaunchOptions.Problem.self) { try options("4097", "800", "2") }
    #expect(throws: LaunchOptions.Problem.self) { try options("1440", "4097", "2") }
    #expect(throws: LaunchOptions.Problem.self) { try options("8000", "8000", "4") }
    #expect(throws: LaunchOptions.Problem.self) { try options("100000", "800", "100") }
}

@MainActor
@Test func buffersRefuseASizeThatIsTooLarge() {
    // Refused before any memory is taken.
    #expect(SurfaceBuffer(frame: CGRect(x: 0, y: 0, width: 8193, height: 1), scale: 1, screenWidth: 8193, island: .fill) == nil)
}
