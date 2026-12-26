import ClaudeCore
import Foundation
import IthildinKit

/// The files the part of Claude Code works with.
struct ClaudePlaces: Equatable {
    /// The settings of Claude Code.
    var settings: URL
    /// Our own folder with the socket and the installed helper.
    var home: URL
    /// The helper as it came with the app.
    var bundledHelper: URL
    /// The line for the settings.
    var command: String

    /// Where Claude Code keeps its notes about the sessions that run. Beside its settings, so with a home of our own it is
    /// never the real one.
    var sessions: URL { settings.deletingLastPathComponent().appendingPathComponent("sessions", isDirectory: true) }
    var helper: URL { home.appendingPathComponent("bin/\(HooksInstaller.marker)") }

    /// With a home of its own the app never comes near the real settings, whatever else is set.
    init(home: HomeFolder, environment: [String: String], userHome: URL, bundledHelper: URL) {
        self.home = home.url
        self.bundledHelper = bundledHelper
        let helper = home.url.appendingPathComponent("bin/\(HooksInstaller.marker)").path
        if home.isOverridden {
            settings = home.url.appendingPathComponent("claude/settings.json")
        } else if let folder = environment["CLAUDE_CONFIG_DIR"], !folder.isEmpty {
            settings = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("settings.json")
        } else {
            settings = userHome.appendingPathComponent(".claude/settings.json")
        }
        // The same settings may be used on another Mac with another name of the user.
        let start = userHome.path + "/"
        let isPlain = helper.dropFirst(start.count).allSatisfy { $0.isLetter || $0.isNumber || " ./-_".contains($0) }
        command = HooksInstaller.command(
            helper: helper.hasPrefix(start) && isPlain ? "\"$HOME/\(helper.dropFirst(start.count))\"" : HooksInstaller.quoted(helper)
        )
    }

    /// Those of this process.
    static func current(home: HomeFolder) -> ClaudePlaces {
        let app = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return ClaudePlaces(
            home: home, environment: ProcessInfo.processInfo.environment, userHome: FileManager.default.homeDirectoryForCurrentUser,
            bundledHelper: app.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent(HooksInstaller.marker)
        )
    }

    /// Puts the helper where the hooks look for it, if it is not the same already.
    func installHelper() throws {
        let new = try Data(contentsOf: bundledHelper), files = FileManager.default
        if (try? Data(contentsOf: helper)) == new && files.isExecutableFile(atPath: helper.path) { return }
        let folder = helper.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Another file under the same name: writing into a program that runs would kill it.
        let temporary = folder.appendingPathComponent(".\(HooksInstaller.marker)-\(UUID().uuidString.prefix(8))")
        do {
            try new.write(to: temporary)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
            guard rename(temporary.path, helper.path) == 0 else { throw HookServer.Problem.system("Cannot write \(helper.path)") }
        } catch {
            try? files.removeItem(at: temporary)
            throw error
        }
    }
}
