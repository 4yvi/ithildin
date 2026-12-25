import Foundation
import IthildinKit
import NotchCore

/// Keeps the settings between the starts: in the defaults of the app, or in a file when `ITHILDIN_HOME` moves everything
/// into another folder.
struct SettingsStore {
    static let key = "settings.v1"

    private enum Place {
        case defaults(UserDefaults)
        case file(URL)
    }

    private let place: Place

    init(home: HomeFolder, defaults: UserDefaults = .standard) {
        place = home.isOverridden ? .file(home.url.appendingPathComponent(Self.key + ".json")) : .defaults(defaults)
    }

    /// The home of this process.
    static var home: HomeFolder {
        HomeFolder(environment: ProcessInfo.processInfo.environment, applicationSupport: .applicationSupportDirectory)
    }

    /// Nil at the first start.
    func load() -> Settings? {
        let data = switch place {
        case .defaults(let defaults): defaults.data(forKey: Self.key)
        case .file(let url): try? Data(contentsOf: url)
        }
        return data.flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
    }

    func save(_ settings: Settings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(settings) else { return }
        switch place {
        case .defaults(let defaults):
            defaults.set(data, forKey: Self.key)
        case .file(let url):
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                NSLog("Ithildin cannot keep its settings: %@", error.localizedDescription)
            }
        }
    }
}
