import AppKit

// Thin letters, as in the design: the system would thicken light ones on black.
UserDefaults.standard.register(defaults: ["AppleFontSmoothing": 0])
if CommandLine.arguments.contains(HintsReplayOptions.name) {
    func leave(_ message: String, _ code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
    let home = SettingsStore.home
    if !home.isOverridden { leave("\(HintsReplayOptions.name) needs ITHILDIN_HOME", 2) }
    do {
        let options = try HintsReplayOptions(Array(CommandLine.arguments.dropFirst()))
        Task {
            do { try await HintsReplayCommand.run(options, home: home) } catch { leave(error.localizedDescription, 1) }
            exit(0)
        }
    } catch { leave("\((error as? LaunchOptions.Problem)?.message ?? error.localizedDescription)\n\(HintsReplayOptions.usage)", 64) }
    RunLoop.main.run()
}
let options: LaunchOptions
var instance: SingleInstance?
do {
    let arguments = Array(CommandLine.arguments.dropFirst()), home = SettingsStore.home
    options = try LaunchOptions(
        arguments: arguments, settings: LaunchOptions.startingSettings(arguments, home: home, store: SettingsStore(home: home))
    )
    if options.command == .benchLive && !home.isOverridden { throw LaunchOptions.Problem(message: "--bench-live needs ITHILDIN_HOME") }
    if case .snapshot(let path) = options.command {
        try SnapshotCommand.run(options, path: path)
        exit(0)
    }
    if options.isLive {
        switch SingleInstance.claim(home: home.url) {
        case .ours(let claimed): instance = claimed
        case .taken where options.command == .benchLive: throw LaunchOptions.Problem(message: "another Ithildin uses this ITHILDIN_HOME")
        case .taken(let hasAnswered):
            // The first one shows its settings, or it hangs.
            if !hasAnswered { NSLog("Another Ithildin runs already and does not answer") }
            exit(hasAnswered ? 0 : 1)
        case .unclear(let error): NSLog("Ithildin cannot tell whether it runs already: %@", error.localizedDescription)
        }
    }
} catch {
    let message = (error as? LaunchOptions.Problem)?.message ?? error.localizedDescription
    FileHandle.standardError.write(Data("\(message)\n\(LaunchOptions.usage)\n".utf8))
    exit(64)
}

let app = NSApplication.shared
let delegate = AppDelegate(options: options)
delegate.instance = instance
app.delegate = delegate
// `DockPresence` changes it while a window is open.
app.setActivationPolicy(.accessory)
app.run()
