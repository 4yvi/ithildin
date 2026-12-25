import AppKit

let options: LaunchOptions
do {
    options = try LaunchOptions(arguments: Array(CommandLine.arguments.dropFirst()))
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
