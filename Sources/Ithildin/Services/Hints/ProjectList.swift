import Foundation
import HintCore
import IthildinKit

/// The folders Claude Code has been started in, from its own file. The file is only ever read.
struct ProjectList: Sendable {
    var file: URL
    var home: String
    /// Folders of this app: its data and the recordings. Nothing in them is read.
    var closed: [String]
    /// Only for the summaries in it.
    var recordings: String?

    static let largest = 8 << 20
    /// Letters of a `CLAUDE.md` that are of any use.
    static let least = 400

    init(home: HomeFolder, environment: [String: String], userHome: URL, recordings: URL?) {
        if home.isOverridden {
            file = home.url.appendingPathComponent("claude.json")
        } else if let folder = environment["CLAUDE_CONFIG_DIR"], !folder.isEmpty {
            file = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(".claude.json")
        } else {
            file = userHome.appendingPathComponent(".claude.json")
        }
        self.home = Self.real(userHome.path) ?? userHome.path
        closed = [home.url.path, recordings?.path].compactMap { $0.map { Self.real($0) ?? $0 } }
        self.recordings = (recordings?.path).flatMap(Self.real)
    }

    /// For the page of the settings.
    func folders(_ settings: HintSettings) -> [ProjectFolder] {
        ProjectFolder.list(
            paths(), settings: settings, home: home,
            temporary: ["/tmp", "/private/tmp", "/private/var/folders", "/var/folders"], closed: closed
        ) { path in [".git", "CLAUDE.md"].contains { FileManager.default.fileExists(atPath: path + "/" + $0) } }
    }

    /// Where to look for answers.
    func plan(_ settings: HintSettings) -> HintIndexer.Plan {
        var places: [HintIndexer.Place] = []
        func add(_ path: String, isMain: Bool = false) {
            guard let path = Self.real(path), !closed.contains(where: { ProjectFolder.holds($0, path) }), !places.contains(where: { $0.path == path }) else { return }
            places.append(HintIndexer.Place(path: path, isMain: isMain))
        }
        if !settings.mainFolder.isEmpty { add(settings.mainFolder, isMain: true) }
        settings.folders.forEach { add($0) }
        if settings.knowsProjects { folders(settings).filter(\.isOn).forEach { add($0.path) } }
        // A project that is switched off is not read as a part of a folder around it either.
        let off = settings.knowsProjects ? settings.excludedProjects.map { Self.real($0) ?? $0 } : []
        return HintIndexer.Plan(places: places, closed: closed + off.filter { path in !places.contains { $0.path == path } }, recordings: recordings)
    }

    /// Where things are: `names` of the notes first, and in the room that is left the beginning of the `CLAUDE.md` of the main
    /// folder. Without one, those of as many places as get a piece worth reading share it.
    static func map(_ settings: HintSettings, _ plan: HintIndexer.Plan, names: String = "", longest: Int = 6000) -> String {
        let names = names.isEmpty ? "" : names + "\n"
        var room = longest - names.count
        if room < Self.least { return names }
        if !settings.mainFolder.isEmpty { return names + beginning(of: settings.mainFolder, room) }
        let texts = plan.places.map { place in
            let text = beginning(of: place.path, longest)
            return text.isEmpty ? "" : "\((place.path as NSString).lastPathComponent)/CLAUDE.md:\n\(text)\n\n"
        }.filter { !$0.isEmpty }.prefix(room / Self.least)
        var parts = Array(texts), count = texts.count
        // What a short one leaves is for the longer ones.
        for index in texts.indices.sorted(by: { texts[$0].count < texts[$1].count }) {
            parts[index] = String(texts[index].prefix(room / count))
            room -= parts[index].count
            count -= 1
        }
        return names + parts.joined()
    }

    private static func beginning(of folder: String, _ longest: Int) -> String {
        guard let file = try? FileHandle(forReadingFrom: URL(fileURLWithPath: folder).appendingPathComponent("CLAUDE.md")),
              // Four bytes are the longest letter.
              let data = try? file.read(upToCount: longest * 4) else { return "" }
        return String(String(decoding: data, as: UTF8.self).prefix(longest))
    }

    /// Only folders that are there.
    private func paths() -> [String] {
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size <= Self.largest,
              let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let projects = json["projects"] as? [String: Any] else { return [] }
        return projects.keys.compactMap(Self.real).sorted()
    }

    /// Without links. Nil when there is no such folder.
    private static func real(_ path: String) -> String? {
        var info = stat()
        guard path.hasPrefix("/"), stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
