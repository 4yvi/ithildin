import Foundation
import Testing
@testable import ClaudeCore

private func json(_ text: String) throws -> JSON { try JSON(Data(text.utf8)) }

@Test func jsonKeepsOrderAndNumbers() throws {
    let text = #"{"z":1.10,"a":[1e5,-0,12345678901234567890,true,null,{}],"é":"\"\\\n\u0001/ 🚀","b":[]}"#
    #expect(try json(text).compact == text)
    let pretty = "{\n  \"z\": 1.10,\n  \"a\": [\n    1,\n    {}\n  ],\n  \"b\": []\n}"
    #expect(try json(pretty).pretty(indent: "  ") == pretty)
    #expect(try json(#""\ud83d\ude80\u00e9\/""#) == .string("🚀é/"))
    #expect(try json(#"{"a":1,"a":2}"#)["a"]?.integer == 2)
}

@Test(arguments: [
    "", "{", "{}}", "{\"a\":1,}", "[1,]", "// no\n{}", "{a:1}", "'a'", "01", "1.", "+1", "nul", "\"\u{1}\"", #""\x""#, #""\ud83d""#,
    #""\udc00""#, #"{"a" 1}"#, String(repeating: "[", count: 100_000)
])
func jsonRefusesNonsense(text: String) {
    #expect(throws: JSON.Problem.self) { try json(text) }
}

@Test func jsonRefusesBrokenLetters() {
    #expect(throws: JSON.Problem.self) { try JSON(Data([0x22, 0xFF, 0x22])) }
}
