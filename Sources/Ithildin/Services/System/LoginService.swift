import Foundation
import ServiceManagement

/// The list of the system with the programs that start at login.
@MainActor
protocol LoginItem {
    /// Never `wrongFolder`, the system does not mind.
    var state: LoginState { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

struct SystemLoginItem: LoginItem {
    var state: LoginState {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Starting together with the Mac. Only the system knows whether it is on: what the owner has switched off there stays off.
@MainActor
final class LoginService: LoginProviding {
    var onChange: () -> Void = {}
    private(set) var loginState = LoginState.off
    private(set) var loginProblem: String?

    private let item: any LoginItem
    /// The system would remember a copy in a folder of downloads or on a disk image, and look for it there at every login.
    private let isInApplications: Bool

    init(item: any LoginItem = SystemLoginItem(), app: URL = Bundle.main.bundleURL, userHome: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.item = item
        isInApplications = Self.isInApplications(app, userHome: userHome)
        loginState = look()
    }

    static func isInApplications(_ app: URL, userHome: URL) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        let folders = ["/Applications/", userHome.appendingPathComponent("Applications").resolvingSymlinksInPath().path + "/"]
        return app.pathExtension == "app" && folders.contains { path.hasPrefix($0) }
    }

    private func look() -> LoginState {
        let state = item.state
        // One that is on can be switched off from everywhere.
        return state == .off && !isInApplications ? .wrongFolder : state
    }

    func readLoginState() {
        let state = look()
        if state == loginState { return }
        (loginState, loginProblem) = (state, nil)
        onChange()
    }

    /// Once, at the first start from Applications. Not when the system has an answer of the owner already.
    func switchOnAtFirstStart(_ memory: ServiceMemory, isWanted: Bool) {
        if !isInApplications || memory.has(.loginWasSet) { return }
        memory.set(.loginWasSet)
        if isWanted && loginState == .off { setLaunchesAtLogin(true) }
    }

    /// Only at the first start and with a click.
    func setLaunchesAtLogin(_ isOn: Bool) {
        readLoginState()
        if isOn && loginState == .wrongFolder { return }
        // The answer has been given to the system, and only there it can be changed.
        if isOn && loginState == .needsApproval { return openLoginSettings() }
        loginProblem = nil
        do {
            if isOn { try item.register() } else { try item.unregister() }
        } catch {
            loginProblem = error.localizedDescription
        }
        loginState = look()
        // The system refuses with an error, too, when it only waits for the owner.
        if isOn == (loginState == .on) || loginState == .needsApproval { loginProblem = nil }
        onChange()
    }

    func openLoginSettings() { item.openSettings() }
}
