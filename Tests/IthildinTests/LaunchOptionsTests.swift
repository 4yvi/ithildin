import Testing
@testable import Ithildin
@testable import NotchCore

@Test func readsArguments() throws {
    let demo = try LaunchOptions(arguments: ["--demo", "--state", "ask,rec", "--mode", "card"])
    #expect(demo.command == .demo && demo.scene.states == [.ask, .rec] && demo.mode == .card)
    let picture = try LaunchOptions(arguments: ["--snapshot", "x.png", "--notch", "200x32", "--backdrop", "light"])
    #expect(picture.command == .snapshot(path: "x.png") && picture.cameraWidth == 200 && picture.barHeight == 32)
    #expect(try LaunchOptions(arguments: []).command == .run)
    let day = try LaunchOptions(arguments: ["--demo", "--calendar", "city", "--day", "1", "--event", "0", "--lang", "ru", "--now", "13:20"])
    #expect(day.settings.calendarStyle == .city && day.dayIndex == 1 && day.event == 0)
    #expect(day.settings.language == .ru && day.scene.minute == 800)
    #expect(try LaunchOptions(arguments: ["--hovering", "--demo"]).hovering == 1)
    #expect(try LaunchOptions(arguments: ["--hovering", "0.35", "--demo"]).hovering == 0.35)
    let mix = try LaunchOptions(arguments: ["--demo", "--mix", "22"])
    #expect(mix.scene.states == DemoMix.all[21].states && mix.scene.minute == DemoMix.all[21].minute)
    let hints = try LaunchOptions(arguments: ["--demo", "--hints", "many", "--hint-mode", "work"])
    #expect(hints.scene.hints == .many && hints.scene.states == [.rec, .hint] && hints.settings.hints.mode == .work)
    #expect(try LaunchOptions(arguments: ["--hints", "ready", "--state", "work,hint"]).scene.states == [.work, .hint])
}

@Test(arguments: [
    ["--state", "nope"], ["--mode"], ["--what"], ["--notch", "12"], ["--snapshot", "--demo"],
    ["--mix", "31"], ["--hints", "loud"], ["--hint-mode", "x"], ["--mix", "0"], ["--now", "25:00"], ["--calendar", "moon"], ["--scale", "50"], ["--height", "1000000"],
    ["--notch", "90000x32"], ["--hovering", "2"], ["--my-voice", "1.5"], ["--their-voice"], ["--versions", "nobody"]
])
func refusesNonsense(arguments: [String]) {
    #expect(throws: LaunchOptions.Problem.self) { try LaunchOptions(arguments: arguments) }
}
