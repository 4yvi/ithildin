import Darwin
import Foundation

/// Adds our hooks to the settings of Claude Code and takes them out again. Everything else in the file stays as it is.
public enum HooksInstaller {
    public enum Problem: Error, Equatable {
        /// Not JSON, or the hooks in it are not where they should be. The file has not been touched.
        case unreadable
        /// Somebody else has written to the file in the meantime. It has not been touched.
        case changedMeanwhile
        case system(String)
    }

    /// The name of the helper.
    public static let marker = "ithildin-hook"
    public static let events = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest",
        "Notification", "Stop", "StopFailure"
    ]

    /// The line for the shell. Without the helper it only takes the event, so nothing breaks when the app is gone.
    /// `helper` is the path in the quotes it needs.
    public static func command(helper: String) -> String {
        "h=\(helper); [ -x \"$h\" ] && exec \"$h\" || cat > /dev/null"
    }

    /// A path in single quotes.
    public static func quoted(_ path: String) -> String { "'" + path.replacing("'", with: "'\\''") + "'" }

    // MARK: - The text

    /// The exact line, whatever home the app had when it wrote it, or just the path of the helper in the home of an Ithildin.
    /// Another program with a similar name is not ours.
    static func isOurs(_ command: String, current: String) -> Bool {
        if command == current { return true }
        let frame = Self.command(helper: "\n").split(separator: "\n")
        if command.hasPrefix(frame[0]), command.hasSuffix(frame[1]), command.count > frame[0].count + frame[1].count {
            return isHelper(command.dropFirst(frame[0].count).dropLast(frame[1].count), in: "/bin/")
        }
        return isHelper(command[...], in: "/Ithildin/bin/")
    }

    /// One path, in quotes or without.
    private static func isHelper(_ word: Substring, in folder: String) -> Bool {
        var path = word
        if let quote = word.first, quote == "'" || quote == "\"" {
            guard word.count > 2, word.last == quote else { return false }
            path = word.dropFirst().dropLast()
            if path.replacing("'\\''", with: "").contains(quote) { return false }
        } else if word.replacing("\\ ", with: "").contains(where: { " \t\n;&|<>()`'\"".contains($0) }) {
            return false
        }
        return path.hasSuffix(folder + marker) && ["/", "~", "$"].contains(path.prefix(1))
    }

    private static func isOurs(_ hook: JSON, _ command: String) -> Bool { hook["command"]?.text.map { isOurs($0, current: command) } == true }

    /// A person may think about a request for as long as it takes. Everything else is a matter of milliseconds.
    private static func hook(_ event: String, _ command: String) -> JSON {
        .object([
            JSON.Member("type", .string("command")), JSON.Member("command", .string(command)),
            JSON.Member("timeout", .number(event == "PermissionRequest" ? "86400" : "5"))
        ])
    }

    public static func status(_ settings: Data?, command: String) -> HookStatus {
        guard let settings, let hooks = (try? JSON(settings))?["hooks"] else { return .notInstalled }
        let groups: [JSON] = (hooks.members ?? []).flatMap { $0.value.items ?? [] }
        guard groups.contains(where: { $0["hooks"]?.items?.contains { isOurs($0, command) } == true }) else { return .notInstalled }
        let isWhole = events.allSatisfy { event in
            (hooks[event]?.items ?? []).contains { $0["hooks"]?.items?.contains(hook(event, command)) == true }
        }
        return isWhole ? .installed : .partial
    }

    /// The new text, or the same one when there is nothing to do. Only our entries come and go, every other byte stays.
    public static func transform(_ settings: Data?, command: String, remove: Bool) throws -> Data {
        // An empty file is as good as none.
        let isEmpty = settings?.allSatisfy { [0x20, 0x0A, 0x0D, 0x09].contains($0) } ?? true
        let old = isEmpty ? Data("{}\n".utf8) : settings ?? Data()
        guard let json = try? JSON(old), json.members != nil, let hooks = (json["hooks"] ?? .object([])).members,
              hooks.allSatisfy({ !events.contains($0.key) || $0.value.items != nil }) else { throw Problem.unreadable }
        let goal = remove ? HookStatus.notInstalled : .installed
        if status(old, command: command) == goal { return settings ?? Data() }

        var text = SettingsText(Array(old))
        // Also those of an earlier version.
        while removeOne(from: &text, command) {}
        if !remove { add(to: &text, command) }
        let new = Data(text.bytes)
        // Nothing may be written that is not exactly what was wanted.
        guard status(new, command: command) == goal else { throw Problem.unreadable }
        return new
    }

    /// The matcher remembers what was there before, as all three mean "everything" to Claude Code and survive when the file
    /// is written anew: "*" when the list of the event is ours too, "" when there was an empty list, none when there was
    /// an empty object of hooks.
    private static func add(to text: inout SettingsText, _ command: String) {
        func find() -> SettingsText.Child? { text.children(of: text.root).last { $0.key == "hooks" } }
        let hadNoEvents = find().map { text.children(of: $0.value).isEmpty } ?? false
        if find() == nil { text.append(.object([]), key: "hooks", to: text.root) }
        for name in events {
            guard let hooks = find()?.value else { return }
            let list = text.children(of: hooks).last { $0.key == name }?.value
            let wasEmpty = list.map { text.children(of: $0).isEmpty } ?? false
            let matcher = hadNoEvents ? [] : [JSON.Member("matcher", .string(wasEmpty ? "" : "*"))]
            let group = JSON.object(matcher + [JSON.Member("hooks", .array([hook(name, command)]))])
            if let list { text.append(group, to: list) } else { text.append(.array([group]), key: name, to: hooks) }
        }
    }

    /// False when none is left.
    private static func removeOne(from text: inout SettingsText, _ command: String) -> Bool {
        let root = text.root, parts = text.children(of: root)
        guard let place = parts.lastIndex(where: { $0.key == "hooks" }) else { return false }
        let hooks = parts[place].value, lists = text.children(of: hooks)
        for (event, list) in lists.enumerated() where text.json(list.value)?.items != nil {
            let groups = text.children(of: list.value)
            for (index, group) in groups.enumerated() {
                guard let entries = text.children(of: group.value).last(where: { $0.key == "hooks" })?.value else { continue }
                let all = text.children(of: entries).map { text.json($0.value).map { isOurs($0, command) } ?? false }
                guard let ours = all.firstIndex(of: true) else { continue }
                let matcher = text.json(group.value)?["matcher"]?.text
                if all.contains(false) {
                    text.remove(ours, from: entries)
                } else if groups.count > 1 || matcher?.isEmpty == true {
                    text.remove(index, from: list.value)
                } else if lists.count > 1 || matcher == nil {
                    text.remove(event, from: hooks)
                } else {
                    text.remove(place, from: root)
                }
                return true
            }
        }
        return false
    }

    // MARK: - The file

    /// Returns the copy of the file as it was before. Nil when there was no file or nothing to change.
    /// `beforeRename` is for the tests.
    @discardableResult
    public static func apply(
        at url: URL, command: String, remove: Bool, now: Date = Date(), beforeRename: () throws -> Void = {}
    ) throws -> URL? {
        // The file may be a link into a folder with dot files: the link stays, the file behind it changes.
        let target = try behindLinks(url.path), old = try read(target)
        if old == nil && remove { return nil }
        let new = try transform(old, command: command, remove: remove)
        if new == old { return nil }
        if old == nil {
            try FileManager.default.createDirectory(
                atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        var info = stat()
        let mode: mode_t = old != nil && stat(target, &info) == 0 ? info.st_mode & 0o777 : 0o600
        let backup = try old.map { try keep($0, of: target, mode: mode, now: now) }

        let temporary = target + ".ithildin-" + UUID().uuidString.prefix(8)
        do {
            try write(new, to: temporary, mode: mode)
            if old != nil { _ = copyfile(target, temporary, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) }
            try beforeRename()
            guard try read(target) == old else { throw Problem.changedMeanwhile }
            guard rename(temporary, target) == 0 else { throw systemProblem() }
        } catch {
            unlink(temporary)
            // Nothing has changed, so there is nothing to go back to.
            if let backup { unlink(backup) }
            throw error
        }
        return backup.map { URL(fileURLWithPath: $0) }
    }

    private static func systemProblem() -> Problem { .system(String(cString: strerror(errno))) }

    private static func behindLinks(_ path: String) throws -> String {
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        let problem = systemProblem(), isMissing = errno == ENOENT
        var info = stat()
        // A link to nowhere, or a file nobody may look at.
        if !isMissing || lstat(path, &info) == 0 { throw problem }
        return path
    }

    /// Nil when there is no file.
    private static func read(_ path: String) throws -> Data? {
        var info = stat()
        if stat(path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw systemProblem()
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size < 16 << 20 else { throw Problem.unreadable }
        do { return try Data(contentsOf: URL(fileURLWithPath: path)) } catch { throw Problem.system(error.localizedDescription) }
    }

    private static func keep(_ data: Data, of path: String, mode: mode_t, now: Date) throws -> String {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyyMMdd-HHmmss"
        let name = path + ".before-ithildin-" + time.string(from: now)
        for number in 1..<100 {
            let backup = number == 1 ? name : name + "-\(number)"
            var info = stat()
            if lstat(backup, &info) == 0 { continue }
            try write(data, to: backup, mode: mode)
            return backup
        }
        throw Problem.system("too many copies")
    }

    /// Only a new file, never over another one.
    private static func write(_ data: Data, to path: String, mode: mode_t) throws {
        let file = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if file < 0 { throw systemProblem() }
        defer { close(file) }
        do {
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
            guard fchmod(file, mode) == 0, fsync(file) == 0 else { throw systemProblem() }
        } catch {
            unlink(path)
            throw error
        }
    }
}
