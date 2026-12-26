import Foundation
import Testing
@testable import IthildinKit

@Test func hexColours() {
    #expect(RGBA(hexString: "#fff") == Palette.white)
    #expect(RGBA(hexString: "d97857") == Palette.claude)
    for wrong in ["nope", "+12345", "#12345", "##12345", ""] { #expect(RGBA(hexString: wrong) == nil, "\(wrong)") }
    #expect(RGBA(hexString: "#75f")?.hexString == "#7755ff" && RGBA(hexString: "7C0AFF")?.hexString == "#7c0aff")
    #expect(Palette.black.contrastWithBlack == 1 && abs(Palette.white.contrastWithBlack - 21) < 0.001)
}

@Test func homeFolderCanBeMoved() {
    let support = URL(fileURLWithPath: "/support")
    let moved = HomeFolder(environment: ["ITHILDIN_HOME": "/tmp/x"], applicationSupport: support)
    #expect(moved.url.path == "/tmp/x")
    #expect(moved.isOverridden)
    let usual = HomeFolder(environment: [:], applicationSupport: support)
    #expect(usual.url.path == "/support/Ithildin")
    #expect(!usual.isOverridden)
}
