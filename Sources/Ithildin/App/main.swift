import AppKit

// Thin letters, as in the design: the system would thicken light ones on black.
UserDefaults.standard.register(defaults: ["AppleFontSmoothing": 0])
let options: LaunchOptions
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
} catch {
    let message = (error as? LaunchOptions.Problem)?.message ?? error.localizedDescription
    FileHandle.standardError.write(Data("\(message)\n\(LaunchOptions.usage)\n".utf8))
    exit(64)
}

let app = NSApplication.shared
let delegate = AppDelegate(options: options)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
