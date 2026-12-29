import Foundation

/// A folder Claude Code has been started in.
public struct ProjectFolder: Equatable, Identifiable, Sendable {
    public var path: String
    /// Holds too much to be taken by itself, or something that is closed. Its owner may switch it on.
    public var isWide: Bool
    public var isOn: Bool

    public var id: String { path }

    public init(path: String, isWide: Bool, isOn: Bool) {
        self.path = path
        self.isWide = isWide
        self.isOn = isOn
    }

    /// The folders with their marks. Paths are absolute and without links. `closed` are the folders of this app, nothing in
    /// them is offered. `isProject`: whether the folder has a `CLAUDE.md` or a `.git` of its own.
    public static func list(
        _ paths: [String], settings: HintSettings, home: String, temporary: [String], closed: [String], isProject: (String) -> Bool
    ) -> [ProjectFolder] {
        var seen: Set<String> = []
        let paths = paths.filter { path in path.hasPrefix("/") && !closed.contains { holds($0, path) } && seen.insert(path).inserted }
        let excluded = Set(settings.excludedProjects), included = Set(settings.includedProjects)
        return paths.map { path in
            let isWide = isWide(path, home: home, temporary: temporary)
                || (paths.contains { $0 != path && holds(path, $0) } && !isProject(path))
            return ProjectFolder(path: path, isWide: isWide, isOn: !excluded.contains(path) && (!isWide || included.contains(path)))
        }
    }

    private static func isWide(_ path: String, home: String, temporary: [String]) -> Bool {
        if holds(path, home) || temporary.contains(where: { holds($0, path) }) { return true }
        if ["Desktop", "Documents", "Downloads"].contains(where: { path == home + "/" + $0 }) { return true }
        // Inside the home folder "private" is a name somebody has chosen, above it is a part of the system.
        let inner = holds(home, path) ? path.dropFirst(home.count) : path[...]
        return inner.split(separator: "/").contains { HintExclusions.isClosed(folder: String($0)) }
    }

    /// The same folder or one in it.
    public static func holds(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }
}
