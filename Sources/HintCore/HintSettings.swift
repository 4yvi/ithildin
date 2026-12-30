import Foundation

/// What kind of talk it is: an interview is answered from common knowledge first, work from the owner's notes.
public enum HintMode: String, Codable, CaseIterable, Sendable { case interview = "int", work }

public enum HintLength: Int, Codable, CaseIterable, Sendable { case short = 1, normal, detailed }

/// A key with its modifiers, as Carbon counts them.
public struct HotKey: Codable, Equatable, Sendable {
    public var code: Int
    public var mods: Int

    public init(code: Int, mods: Int) {
        self.code = code
        self.mods = mods
    }

    /// ⌘, ⇧, ⌥ and ⌃.
    private static let knownMods = 0x1b00

    /// Another number in the file of the settings is no key at all.
    var isPossible: Bool { (0...0xffff).contains(code) && mods & ~Self.knownMods == 0 }
}

public struct HintSettings: Codable, Equatable, Sendable {
    /// Not kept: it holds until the hints are switched off, and they always begin with this one.
    public var mode = HintMode.work
    public var length = HintLength.normal
    /// Seconds a card stays after its answer is written. Zero: until it is closed.
    public var lifeSeconds = 60
    /// The glow of the timer, 0 to 3.
    public var glow = 0
    public var mainFolder = ""
    /// Look in every folder where Claude Code has been started.
    public var knowsProjects = true
    public var excludedProjects: [String] = []
    /// Folders too wide to be taken by themselves, such as the Desktop, that the owner switched on.
    public var includedProjects: [String] = []
    public var folders: [String] = []
    public var searchesDeeper = true
    public var hotKey: HotKey?

    public static let lives = [30, 60, 120, 300, 0]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case length = "long", lifeSeconds = "life", glow, mainFolder = "dir", knowsProjects = "glob"
        case excludedProjects = "off", includedProjects = "on", folders = "add", searchesDeeper = "deep", hotKey = "key"
    }

    /// One wrong value does not lose the others: a folder that was switched off stays off.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? box.decode(T.self, forKey: key)) ?? usual }
        length = read(.length, length)
        lifeSeconds = read(.lifeSeconds, lifeSeconds)
        if !Self.lives.contains(lifeSeconds) { lifeSeconds = 60 }
        glow = min(max(read(.glow, glow), 0), 3)
        mainFolder = read(.mainFolder, mainFolder)
        knowsProjects = read(.knowsProjects, knowsProjects)
        excludedProjects = read(.excludedProjects, excludedProjects)
        includedProjects = read(.includedProjects, includedProjects)
        folders = read(.folders, folders)
        searchesDeeper = read(.searchesDeeper, searchesDeeper)
        hotKey = (try? box.decode(HotKey.self, forKey: .hotKey)).flatMap { $0.isPossible ? $0 : nil }
    }
}
