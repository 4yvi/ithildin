import AppKit
import ClaudeCore

/// What has to be known about a process. Tests bring their own.
struct Processes: Sendable {
    /// When it has begun. Nil when it is gone or belongs to somebody else.
    var begun: @Sendable (Int32) -> Date?
    /// The program with windows it runs in.
    var program: @Sendable (Int32) -> RunningProgram?
    /// The one that has started it.
    var parent: @Sendable (Int32) -> Int32? = { _ in nil }

    static let live = Processes(
        begun: { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(), info.pbi_status != SZOMB else { return nil }
            return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
        },
        program: { pid in
            var pid = pid
            for _ in 0..<20 {
                var info = proc_bsdshortinfo()
                let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
                guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_ppid > 1 else { return nil }
                pid = Int32(info.pbsi_ppid)
                if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return RunningProgram(app) }
            }
            return nil
        },
        parent: { pid in
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? Int32(info.pbsi_ppid) : nil
        }
    )
}

/// The folder where every running Claude Code keeps a small file about itself. Only `<pid>.json` is ever opened, and only
/// for reading: the keys that lie beside them are none of our business.
struct SessionFolder: Sendable {
    var url: URL
    var processes = Processes.live
    /// Those that work for the hints. They are no sessions of the owner.
    var ours: @Sendable () -> Set<Int32> = { ClaudeProcess.running }

    static let largest = 64 << 10, mostFiles = 200

    /// Whether it is one of ours, or was started by one of them.
    func isOurs(_ pid: Int32) -> Bool {
        let ours = ours()
        if ours.isEmpty { return false }
        var next: Int32? = pid
        for _ in 0...5 {
            guard let pid = next, pid > 1 else { return false }
            if ours.contains(pid) { return true }
            next = processes.parent(pid)
        }
        return false
    }

    /// Every process that still runs, with the program around it.
    func readAll() -> [Int32: SessionReading] {
        guard let folder = open() else { return [:] }
        defer { close(folder) }
        var readings: [Int32: SessionReading] = [:]
        for pid in Self.pids(in: folder) where readings.count < Self.mostFiles {
            guard let begun = processes.begun(pid), !isOurs(pid) else { continue }
            var reading = Self.read(pid, begun: begun, in: folder)
            if case .file(var file) = reading {
                file.host = processes.program(pid)?.id
                reading = .file(file)
            }
            readings[pid] = reading
        }
        return readings
    }

    func read(_ pid: Int32) -> SessionReading {
        guard !isOurs(pid), let begun = processes.begun(pid), let folder = open() else { return .none }
        defer { close(folder) }
        return Self.read(pid, begun: begun, in: folder)
    }

    private func open() -> Int32? {
        let folder = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if folder < 0 { return nil }
        var info = stat()
        if fstat(folder, &info) == 0 && info.st_uid == getuid() { return folder }
        close(folder)
        return nil
    }

    private static func pids(in folder: Int32) -> [Int32] {
        // Closing the list closes its descriptor too.
        let copy = dup(folder)
        guard let list = fdopendir(copy) else {
            close(copy)
            return []
        }
        defer { closedir(list) }
        var pids: [Int32] = []
        while let entry = readdir(list) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name.hasSuffix(".json"), let pid = Int32(name.dropLast(5)), pid > 1, name == "\(pid).json" { pids.append(pid) }
        }
        return pids
    }

    private static func read(_ pid: Int32, begun: Date, in folder: Int32) -> SessionReading {
        // Without waiting: it could be a pipe with nobody at the other end.
        let file = openat(folder, "\(pid).json", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if file < 0 { return .none }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= largest else { return .none }
        var bytes = [UInt8](repeating: 0, count: largest + 1), count = 0
        while count < bytes.count {
            let more = bytes.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress.map { $0 + count }, $0.count - count) }
            if more < 0 && errno == EINTR { continue }
            if more < 0 { return .unclear }
            if more == 0 { break }
            count += more
        }
        guard count <= largest, let json = try? JSON(Data(bytes[..<count])) else { return .unclear }
        return SessionFile(json, pid: pid, begun: begun).map { .file($0) } ?? .none
    }
}
