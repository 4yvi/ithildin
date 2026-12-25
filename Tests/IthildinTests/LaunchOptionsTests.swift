import Testing
@testable import Ithildin
@testable import NotchCore

@Test func readsArguments() throws {
    let demo = try LaunchOptions(arguments: ["--demo", "--state", "ask,rec", "--mode", "card"])
    #expect(demo.command == .demo && demo.states == [.ask, .rec] && demo.mode == .card)
    let picture = try LaunchOptions(arguments: ["--snapshot", "x.png", "--notch", "200x32", "--backdrop", "light"])
    #expect(picture.command == .snapshot(path: "x.png") && picture.cameraWidth == 200 && picture.barHeight == 32)
    #expect(try LaunchOptions(arguments: []).command == .run)
}

@Test(arguments: [["--state", "nope"], ["--mode"], ["--what"], ["--notch", "12"], ["--snapshot", "--demo"]])
func refusesNonsense(arguments: [String]) {
    #expect(throws: LaunchOptions.Problem.self) { try LaunchOptions(arguments: arguments) }
}
