import Foundation
import Testing
@testable import Ithildin

/// The list of the system, made up.
@MainActor
private final class MadeUpLogin: LoginItem {
    struct Refusal: LocalizedError { var errorDescription: String? { "Operation not permitted" } }

    var state = LoginState.off
    /// What registering leads to. Nil: an error, and nothing changes.
    var result: LoginState? = .on
    var calls: [String] = []

    func register() throws {
        calls.append("register")
        guard let result else { throw Refusal() }
        state = result
        if result == .needsApproval { throw Refusal() }
    }

    func unregister() throws {
        calls.append("unregister")
        state = .off
    }

    func openSettings() { calls.append("settings") }
}

@MainActor
private func service(_ item: MadeUpLogin, _ memory: ServiceMemory, at app: String = "/Applications/Ithildin.app") -> LoginService {
    LoginService(memory: memory, item: item, app: URL(fileURLWithPath: app), userHome: URL(fileURLWithPath: "/nowhere"))
}

@MainActor
@Test func theSwitchOfTheLoginSaysWhatTheSystemSays() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let item = MadeUpLogin(), login = service(item, ServiceMemory(home: homeFolder(folder)))
    #expect(login.loginState == .off && item.calls.isEmpty)
    login.setLaunchesAtLogin(true)
    #expect(login.loginState == .on && item.calls == ["register"])
    // Switched off in the settings of the system: nobody switches it on again.
    item.state = .off
    login.readLoginState()
    #expect(login.loginState == .off && item.calls == ["register"])
    item.result = nil
    login.setLaunchesAtLogin(true)
    #expect(login.loginState == .off && login.loginProblem == "Operation not permitted")
    // Waiting for the owner is no error, and a click leads to where the answer is given.
    item.result = .needsApproval
    login.setLaunchesAtLogin(true)
    #expect(login.loginState == .needsApproval && login.loginProblem == nil)
    item.calls = []
    login.setLaunchesAtLogin(true)
    #expect(item.calls == ["settings"])
}

@MainActor
@Test func onlyAnInstalledAppStartsAtLogin() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let memory = ServiceMemory(home: homeFolder(folder)), item = MadeUpLogin()
    for app in ["/Volumes/Ithildin/Ithildin.app", "/nowhere/Downloads/Ithildin.app", "/Applications/Ithildin"] {
        let login = service(item, memory, at: app)
        login.switchOnAtFirstStart(isWanted: true)
        login.setLaunchesAtLogin(true)
        #expect(login.loginState == .wrongFolder && item.calls.isEmpty, "\(app)")
    }
    #expect(service(MadeUpLogin(), memory, at: "/nowhere/Applications/Ithildin.app").loginState == .off)
    // Moved to Applications: now it is switched on, at the second try, but not again after the owner has switched it off.
    item.result = nil
    service(item, memory).switchOnAtFirstStart(isWanted: true)
    #expect(item.state == .off && !memory.has(.loginWasSet))
    (item.result, item.calls) = (.on, [])
    service(item, memory).switchOnAtFirstStart(isWanted: true)
    #expect(item.state == .on && item.calls == ["register"])
    item.state = .off
    service(item, memory).switchOnAtFirstStart(isWanted: true)
    #expect(item.state == .off && item.calls == ["register"])
    // With a home of its own the app has nothing to do with the list of the system, and the first start comes once.
    let live = LiveServices(home: homeFolder(folder))
    #expect(live.login == nil && !live.services.login.isReady)
    #expect(memory.isFirstStart() && !memory.isFirstStart())
}

/// The one that waits is another process in truth, so it must not keep the main thread.
private func claim(_ home: URL, patience: TimeInterval = 10) async -> SingleInstance.Claim {
    await Task.detached { SingleInstance.claim(home: home, patience: patience) }.value
}

@MainActor
@Test func theSecondCopyCallsTheFirstOrTakesItsPlace() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    var first: SingleInstance?, calls = 0
    if case .ours(let instance) = await claim(folder) { first = instance }
    #expect(first != nil)
    // It does not listen yet, but hears of it later.
    guard case .taken(hasAnswered: false) = await claim(folder, patience: 0) else { return #expect(Bool(false), "two of them") }
    first?.watch { calls += 1 }
    #expect(calls == 1)
    guard case .taken(hasAnswered: true) = await claim(folder) else { return #expect(Bool(false), "no answer") }
    #expect(calls == 2)
    // While it quits it does not answer, and the next one waits for its place.
    first?.leave()
    async let next = claim(folder)
    try await Task.sleep(for: .milliseconds(100))
    first = nil
    guard case .ours = await next else { return #expect(Bool(false), "nobody is left") }
    #expect(calls == 2)
}
