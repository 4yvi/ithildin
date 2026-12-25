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

    /// By this our entries are known.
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

    private static func isOurs(_ hook: JSON) -> Bool { hook["command"]?.text?.contains(marker) == true }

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
        guard groups.contains(where: { $0["hooks"]?.items?.contains(where: isOurs) == true }) else { return .notInstalled }
        let isWhole = events.allSatisfy { event in
            (hooks[event]?.items ?? []).contains { $0["hooks"]?.items?.contains(hook(event, command)) == true }
        }
        return isWhole ? .installed : .partial
    }

    /// The new text, or the same one when there is nothing to do.
    public static func transform(_ settings: Data?, command: String, remove: Bool) throws -> Data {
        // An empty file is as good as none.
        let isEmpty = settings?.allSatisfy { [0x20, 0x0A, 0x0D, 0x09].contains($0) } ?? true
        let old: Data? = isEmpty ? nil : settings
        var root = JSON.object([])
        if let old {
            guard let json = try? JSON(old), json.members != nil else { throw Problem.unreadable }
            root = json
        }
        var hooks = root["hooks"] ?? .object([])
        guard let members = hooks.members else { throw Problem.unreadable }
        if status(old, command: command) == (remove ? .notInstalled : .installed) { return settings ?? Data() }

        let others = members.map(\.key).filter { !events.contains($0) }
        for name in events + others {
            guard let groups = (hooks[name] ?? .array([])).items else {
                // Something we do not know. It matters only where we want to write.
                if events.contains(name) { throw Problem.unreadable }
                continue
            }
            var kept: [JSON] = groups.compactMap(withoutOurs)
            if !remove && events.contains(name) {
                kept.append(.object([JSON.Member("matcher", .string("*")), JSON.Member("hooks", .array([hook(name, command)]))]))
            }
            if kept != groups { hooks.set(name, to: kept.isEmpty ? nil : .array(kept)) }
        }
        root.set("hooks", to: hooks.members?.isEmpty == true ? nil : hooks)

        let text = old.map { String(bytes: $0, encoding: .utf8) ?? "" } ?? "\n"
        return Data((root.pretty(indent: indent(of: text)) + (text.hasSuffix("\n") ? "\n" : "")).utf8)
    }

    /// Nil when nothing else was in the group.
    private static func withoutOurs(_ group: JSON) -> JSON? {
        guard let all = group["hooks"]?.items, all.contains(where: isOurs) else { return group }
        let others = all.filter { !isOurs($0) }
        if others.isEmpty { return nil }
        var group = group
        group.set("hooks", to: .array(others))
        return group
    }

    /// The step of the first line that has one.
    private static func indent(of text: String) -> String {
        for line in text.utf8.split(separator: 0x0A).dropFirst() {
            let space = line.prefix { $0 == 0x20 || $0 == 0x09 }
            if !space.isEmpty && space.count < line.count { return String(bytes: space, encoding: .utf8) ?? "  " }
        }
        return "  "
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
