import Darwin
import MachO

// Claude Code runs this on every hook. It hands the event over to the app and leaves. Only for a permission it waits
// until the app has an answer. Whatever goes wrong, it says nothing and exits with 0: Claude Code then decides as if
// there were no hook. The exit code is never 2, which would block the tool.
//
// The talk is made of lines. From here: {"v":1,"pid":…,"hostBundleID":…,"event":…}. From the app, only for a permission:
// "+" as soon as it has taken the request, then the text to print. The end of the connection means no answer.

/// Milliseconds since the start of the Mac, without its sleep.
func clockMs() -> Int { Int(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000) }

struct Deadline {
    private let end: Int

    init(afterMs time: Int) { end = clockMs() + time }

    var leftMs: Int { max(0, end - clockMs()) }
}

enum Hook {
    static let largest = 4 << 20

    static func run() {
        // Whoever started us may have left other habits. A signal to end has to end this at once.
        signal(SIGTERM, SIG_DFL)
        signal(SIGPIPE, SIG_IGN)
        var none = sigset_t()
        sigemptyset(&none)
        sigprocmask(SIG_SETMASK, &none, nil)

        let deadline = Deadline(afterMs: 300), parent = getppid()
        guard let event = readEvent(deadline), let app = connectToApp() else { return }
        guard send(envelope(event, parent: parent), to: app, deadline) else { return }
        // The app has to take the request in a moment too, or it hangs.
        if isPermission(event) { waitForAnswer(app, Deadline(afterMs: deadline.leftMs + 100), parent: parent) }
    }

    // MARK: - The event

    /// All of the input is taken even when it is of no use, so that Claude Code never writes into a closed pipe.
    private static func readEvent(_ deadline: Deadline) -> [UInt8]? {
        var event: [UInt8] = [], piece = [UInt8](repeating: 0, count: 1 << 16), isTooLarge = false
        while true {
            guard isReady(STDIN_FILENO, POLLIN, deadline.leftMs) else { return nil }
            let count = read(STDIN_FILENO, &piece, piece.count)
            if count < 0 && errno == EINTR { continue }
            if count < 0 { return nil }
            if count == 0 { return isTooLarge || event.isEmpty ? nil : event }
            if event.count + count > largest {
                isTooLarge = true
                event = []
            }
            // Outside of strings, where alone it can stand, a new line is a space. Ours ends the message.
            if !isTooLarge { event += piece[..<count].map { $0 == 0x0A || $0 == 0x0D ? 0x20 : $0 } }
        }
    }

    /// Inside of a string the quotes would have backslashes, so this can only be a key. The app knows better: if this is
    /// wrong, it just closes the connection.
    private static func isPermission(_ event: [UInt8]) -> Bool {
        let key = Array("\"hook_event_name\"".utf8), value = Array("\"PermissionRequest\"".utf8)
        return event.withUnsafeBytes { event -> Bool in
            guard let base = event.baseAddress else { return false }
            var start = 0
            while let found = memmem(base + start, event.count - start, key, key.count) {
                var at = UnsafeRawPointer(found) - base + key.count
                start = at
                while at < event.count, [0x20, 0x09, 0x3A].contains(event[at]) { at += 1 }
                if event[at...].starts(with: value) { return true }
            }
            return false
        }
    }

    private static func envelope(_ event: [UInt8], parent: pid_t) -> [UInt8] {
        var host = "null"
        if let name = variable("__CFBundleIdentifier"), name.utf8.count <= 200, name.utf8.allSatisfy(isPartOfName) { host = "\"\(name)\"" }
        return Array("{\"v\":1,\"pid\":\(parent),\"hostBundleID\":\(host),\"event\":".utf8) + event + Array("}\n".utf8)
    }

    private static func isPartOfName(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x2E, 0x5F: true
        default: false
        }
    }

    /// Nil when it is empty too.
    private static func variable(_ name: String) -> String? {
        guard let value = getenv(name) else { return nil }
        return value.pointee == 0 ? nil : String(cString: value)
    }

    // MARK: - The app

    /// Once installed this lies in the folder "bin" of the home of the app. In the build folder it has to be told.
    private static var home: String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size) + 1)
        if _NSGetExecutablePath(&path, &size) == 0, let real = realpath(path, nil) {
            defer { free(real) }
            var parts = String(cString: real).split(separator: "/")
            if parts.count > 2 && parts[parts.count - 2] == "bin" {
                parts.removeLast(2)
                return "/" + parts.joined(separator: "/")
            }
        }
        return variable("ITHILDIN_HOME") ?? variable("HOME").map { $0 + "/Library/Application Support/Ithildin" }
    }

    /// Never waits: a local socket answers at once or not at all.
    private static func connectToApp() -> Int32? {
        guard let path = home.map({ Array("\($0)/hook.sock".utf8) }) else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let app = socket(AF_UNIX, SOCK_STREAM, 0)
        if app < 0 { return nil }
        _ = fcntl(app, F_SETFL, O_NONBLOCK)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(app, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        var user = uid_t.max, group = gid_t.max
        // Only the app of the same person may hear what Claude does, and answer.
        return result == 0 && getpeereid(app, &user, &group) == 0 && user == geteuid() ? app : nil
    }

    private static func send(_ message: [UInt8], to app: Int32, _ deadline: Deadline) -> Bool {
        var sent = 0
        while sent < message.count {
            let count = message[sent...].withUnsafeBytes { write(app, $0.baseAddress, $0.count) }
            if count > 0 {
                sent += count
            } else if count < 0 && errno == EAGAIN {
                if !isReady(app, POLLOUT, deadline.leftMs) { return false }
            } else if count == 0 || errno != EINTR {
                return false
            }
        }
        return true
    }

    /// `deadline` is for the first sign of life. After it the owner has all the time in the world.
    private static func waitForAnswer(_ app: Int32, _ deadline: Deadline, parent: pid_t) {
        var lines: [UInt8] = [], piece = [UInt8](repeating: 0, count: 1 << 14), isTaken = false, seen = 0
        while true {
            if isReady(app, POLLIN, isTaken ? 2000 : deadline.leftMs) {
                let count = read(app, &piece, piece.count)
                if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                if count <= 0 { return }
                lines += piece[..<count]
                if lines.count > largest { return }
            } else if !isTaken {
                return
            }
            if !isTaken && lines.count > 1 {
                guard lines.starts(with: Array("+\n".utf8)) else { return }
                isTaken = true
                lines.removeFirst(2)
            }
            // Half an answer is none.
            if isTaken {
                if let end = lines[seen...].firstIndex(of: 0x0A) { return say(Array(lines[...end])) }
                seen = lines.count
            }
            // Claude Code is gone, there is nobody to answer to.
            if getppid() != parent { return }
        }
    }

    private static func say(_ answer: [UInt8]) {
        var said = 0
        while said < answer.count {
            let count = answer[said...].withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            if count <= 0 && errno != EINTR { return }
            said += max(0, count)
        }
    }

    private static func isReady(_ file: Int32, _ events: Int32, _ timeMs: Int) -> Bool {
        let deadline = Deadline(afterMs: timeMs)
        while true {
            var wanted = pollfd(fd: file, events: Int16(events), revents: 0)
            let count = poll(&wanted, 1, Int32(deadline.leftMs))
            if count >= 0 { return count > 0 }
            if errno != EINTR { return false }
        }
    }
}

Hook.run()
exit(0)
