import AppKit
import NotchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private var controller: NotchController?

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchController()
        self.controller = controller
        switch options.command {
        case .bench(let isAboutWork):
            Task {
                let isGood = await BenchCommand.run(controller, isAboutWork: isAboutWork)
                exit(isGood ? 0 : 1)
            }
        case .demo:
            controller.light = options.lightSettings
            if let burst = options.burst { controller.bursts.common = burst }
            controller.show(options.states, mode: options.mode, content: options.content)
        case .run, .snapshot:
            break
        }
    }
}
