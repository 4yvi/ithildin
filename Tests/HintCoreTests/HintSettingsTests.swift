import Foundation
@testable import HintCore
import Testing

struct HintSettingsTests {
    @Test func aWrongValueDoesNotLoseTheOthers() throws {
        let json = #"{"mode":"int","life":7,"glow":9,"off":["/a/b"],"glob":false}"#
        let read = try JSONDecoder().decode(HintSettings.self, from: Data(json.utf8))
        // An interview is over when the hints are switched off.
        #expect(read.mode == .work && read.lifeSeconds == 60 && read.glow == 3)
        #expect(read.excludedProjects == ["/a/b"] && !read.knowsProjects)
        #expect(try JSONDecoder().decode(HintSettings.self, from: JSONEncoder().encode(read)) == read)
    }
}
