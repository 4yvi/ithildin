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

    /// Nil at the first start, and when nothing can be made of what is there.
    func load() -> Settings? {
        guard case .found(let data) = read(), Self.object(data) != nil else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: data)
    }

    /// What another version has kept under names we do not know stays. What cannot be read at all is put aside first.
    func save(_ settings: Settings) {
        do {
            guard var new = Self.object(try JSONEncoder().encode(settings)) else { return }
            switch read() {
            case .nothing: break
            case .found(let data):
                if let old = Self.object(data) {
                    new.merge(old.filter { !Settings.keys.contains($0.key) }) { ours, _ in ours }
                } else {
                    try putAside(data)
                }
            case .locked: try putAside(nil)
            }
            try write(JSONSerialization.data(withJSONObject: new, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]))
        } catch {
            NSLog("Ithildin cannot keep its settings: %@", error.localizedDescription)
        }
    }

    // MARK: - The place

    private enum Content {
        case nothing
        case found(Data)
        /// There is a file, but it does not open.
        case locked
    }

    private static func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }

    private func read() -> Content {
        switch place {
        case .defaults(let defaults):
            if let data = defaults.data(forKey: Self.key) { return .found(data) }
            return defaults.object(forKey: Self.key) == nil ? .nothing : .locked
        case .file(let url):
            if let data = try? Data(contentsOf: url) { return .found(data) }
            return FileManager.default.fileExists(atPath: url.path) ? .locked : .nothing
        }
    }

    private func write(_ data: Data) throws {
        switch place {
        case .defaults(let defaults): defaults.set(data, forKey: Self.key)
        case .file(let url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }

    /// Next to its place, under a name of its own, so that an earlier one is not lost. Nil moves what does not open.
    private func putAside(_ data: Data?) throws {
        let name = ".unreadable-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4))"
        switch place {
        case .defaults(let defaults): defaults.set(data ?? defaults.object(forKey: Self.key), forKey: Self.key + name)
        case .file(let url):
            let copy = URL(fileURLWithPath: url.path + name)
            if let data { try data.write(to: copy) } else { try FileManager.default.moveItem(at: url, to: copy) }
        }
    }
}
