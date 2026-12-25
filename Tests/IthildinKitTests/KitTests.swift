import Foundation
import Testing
@testable import IthildinKit

@Test func hexColours() {
    #expect(RGBA(hexString: "#fff") == Palette.white)
    #expect(RGBA(hexString: "d97857") == Palette.claude)
    #expect(RGBA(hexString: "nope") == nil)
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
