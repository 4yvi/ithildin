import CalendarCore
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
private func service(_ item: MadeUpLogin, at app: String = "/Applications/Ithildin.app") -> LoginService {
    LoginService(item: item, app: URL(fileURLWithPath: app), userHome: URL(fileURLWithPath: "/nowhere"))
}

@MainActor
@Test func theSwitchOfTheLoginSaysWhatTheSystemSays() {
    let item = MadeUpLogin(), login = service(item)
    #expect(login.loginState == .off && item.calls.isEmpty)
    login.switchOnAtFirstStart()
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
    login.switchOnAtFirstStart()
    #expect(item.calls.isEmpty)
    login.setLaunchesAtLogin(true)
    #expect(item.calls == ["settings"])
}

@MainActor
@Test func onlyAnInstalledAppStartsAtLogin() throws {
    for app in ["/Volumes/Ithildin/Ithildin.app", "/nowhere/Downloads/Ithildin.app", "/Applications/Ithildin"] {
        let item = MadeUpLogin(), login = service(item, at: app)
        login.switchOnAtFirstStart()
        login.setLaunchesAtLogin(true)
        #expect(login.loginState == .wrongFolder && item.calls.isEmpty, "\(app)")
    }
    #expect(service(MadeUpLogin(), at: "/nowhere/Applications/Ithildin.app").loginState == .off)
    // With a home of its own the app has nothing to do with the list of the system, and the first start comes once.
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let live = LiveServices(home: homeFolder(folder))
    #expect(live.login == nil && !live.services.login.isReady)
    #expect(ServiceMemory(home: homeFolder(folder)).isFirstStart() && !ServiceMemory(home: homeFolder(folder)).isFirstStart())
}

@MainActor
@Test func theSecondCopyCallsTheFirst() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    func claim() -> SingleInstance? { if case .ours(let instance) = SingleInstance.claim(home: folder) { instance } else { nil } }
    var first = claim(), calls = 0
    #expect(first != nil && claim() == nil)
    // It has been called before it began to listen.
    first?.watch { calls += 1 }
    #expect(calls == 1)
    #expect(claim() == nil)
    try await until { calls == 2 }
    first = nil
    try await until { claim() != nil }
}

@Test func theSoundNeedsBothPermissions() {
    #expect(SoundPermissions(microphone: .granted, hasCallAudio: true).state == .granted)
    let half = SoundPermissions(microphone: .granted, hasCallAudio: false)
    #expect(half.state == .unknown && half.lacksOnlyCallAudio)
    #expect(SoundPermissions(microphone: .denied, hasCallAudio: true).state == .denied && SoundPermissions().state == .unknown)
}
