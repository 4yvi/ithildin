import ClaudeCore
import Darwin
import Foundation

/// The local socket `ithildin-hook` talks to. Lives on a queue of its own, so a busy screen never keeps Claude waiting.
/// Everything mutable is touched on that queue only.
final class HookServer: @unchecked Sendable {
    enum Message: Sendable {
        /// `request` names the connection that waits for an answer. Then `hold` or `drop` has to follow.
        case event(HookEnvelope, request: String?)
        /// The hook has gone before it was answered. `wasHeld`: it had known that the request was taken.
        case closed(request: String, wasHeld: Bool)
        /// An answer has not got through as a whole, so there was none.
        case lost(session: String)
    }

    struct Problem: LocalizedError, Equatable {
        var errorDescription: String?

        init(_ text: String) { errorDescription = text }

        static func system(_ what: String) -> Problem { Problem("\(what): \(String(cString: strerror(errno)))") }
    }

    static let longestLine = (4 << 20) + 1024, mostConnections = 64
    /// The hook itself gives up much earlier.
    private static let patience = DispatchTimeInterval.seconds(2)

    private final class Connection {
        enum Stage { case reading, asked, held, answered }

        let id: String, file: Int32, source: any DispatchSourceRead
        var line = Data(), stage = Stage.reading, session = ""
        /// What of the answer is still to be written.
        var rest: ArraySlice<UInt8> = []

        init(id: String, file: Int32, source: any DispatchSourceRead) {
            (self.id, self.file, self.source) = (id, file, source)
        }
    }

    let path: String
    private let queue = DispatchQueue(label: "io.github.4yvi.Ithildin.hooks", qos: .userInitiated)
    private let receive: @Sendable (Message) -> Void
    private var listener: (any DispatchSourceRead)?
    private var connections: [String: Connection] = [:]
    private var count = 0

    /// `receive` is called on the queue of the server, in the order things happen.
    init(folder: URL, receive: @escaping @Sendable (Message) -> Void) {
        path = folder.appendingPathComponent("hook.sock").path
        self.receive = receive
    }

    // MARK: - Beginning and end

    func start() throws { try queue.sync { try listen() } }

    /// Whoever still waits sees the end of the connection, which is no answer.
    func stop() {
        queue.sync {
            for connection in Array(connections.values) { close(connection) }
            guard let listener else { return }
            self.listener = nil
            listener.cancel()
            unlink(path)
        }
    }

    private func listen() throws {
        if listener != nil { return }
        try makePrivateFolder()
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Problem("The path of the socket is too long: \(path)") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        func with(_ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
        }

        // A socket left behind by a crash answers nobody. A living one belongs to another Ithildin.
        let probe = try makeSocket(), isTaken = with { connect(probe, $0, $1) } == 0
        Darwin.close(probe)
        if isTaken { throw Problem("Another Ithildin listens already") }
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK else { throw Problem("Something else is at \(path)") }
            unlink(path)
        }

        let file = try makeSocket()
        guard with({ bind(file, $0, $1) }) == 0, chmod(path, 0o600) == 0, Darwin.listen(file, 128) == 0 else {
            let problem = Problem.system("Cannot listen at \(path)")
            Darwin.close(file)
            throw problem
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        source.setEventHandler { [weak self] in self?.accept(from: file) }
        source.setCancelHandler { Darwin.close(file) }
        listener = source
        source.resume()
    }

    /// Nobody else may even see the socket.
    private func makePrivateFolder() throws {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard stat(folder, &info) == 0, info.st_uid == geteuid() else { throw Problem("\(folder) belongs to somebody else") }
        if info.st_mode & 0o777 != 0o700, chmod(folder, 0o700) != 0 { throw Problem.system("Cannot close \(folder) to others") }
    }

    private func makeSocket() throws -> Int32 {
        let file = socket(AF_UNIX, SOCK_STREAM, 0)
        if file < 0 { throw Problem.system("No socket") }
        Self.prepare(file)
        return file
    }

    private static func prepare(_ file: Int32) {
        _ = fcntl(file, F_SETFL, O_NONBLOCK)
        // Programs the app starts must not keep a hook waiting after the app has gone.
        _ = fcntl(file, F_SETFD, FD_CLOEXEC)
        var isOn: Int32 = 1
        setsockopt(file, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
    }

    // MARK: - Connections

    private func accept(from listening: Int32) {
        while true {
            let file = Darwin.accept(listening, nil, nil)
            if file < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                if errno == EMFILE || errno == ENFILE { rest() }
                return
            }
            Self.prepare(file)
            var user = uid_t.max, group = gid_t.max
            guard connections.count < Self.mostConnections, getpeereid(file, &user, &group) == 0, user == geteuid() else {
                Darwin.close(file)
                continue
            }
            add(file)
        }
    }

    /// No room for another file: trying again at once would only heat the processor.
    private func rest() {
        guard let listener else { return }
        listener.suspend()
        queue.asyncAfter(deadline: .now() + 1) { listener.resume() }
    }

    private func add(_ file: Int32) {
        count += 1
        let id = "\(count)", source = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        connections[id] = Connection(id: id, file: file, source: source)
        source.setEventHandler { [weak self] in self?.read(id) }
        source.setCancelHandler { Darwin.close(file) }
        source.resume()
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, let connection = connections[id], connection.stage == .reading else { return }
            close(connection)
        }
    }

    private func close(_ connection: Connection) {
        connections[connection.id] = nil
        connection.source.cancel()
    }

    private func read(_ id: String) {
        guard let connection = connections[id] else { return }
        var piece = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = Darwin.read(connection.file, &piece, piece.count)
            if count < 0 && errno == EINTR { continue }
            if count < 0 && errno == EAGAIN { return }
            if count <= 0 { return hasGone(connection) }
            // After its question a hook has nothing more to say.
            guard connection.stage == .reading else { continue }
            let end = piece[..<count].firstIndex(of: 0x0A)
            connection.line.append(contentsOf: piece[..<(end ?? count)])
            if connection.line.count > Self.longestLine { return close(connection) }
            if end != nil {
                take(connection)
                if connections[id] == nil { return }
            }
        }
    }

    private func hasGone(_ connection: Connection) {
        close(connection)
        if connection.stage == .answered { return receive(.lost(session: connection.session)) }
        if connection.stage != .reading { receive(.closed(request: connection.id, wasHeld: connection.stage == .held)) }
    }

    private func take(_ connection: Connection) {
        let envelope = HookEnvelope(line: connection.line)
        connection.line = Data()
        guard let envelope else { return close(connection) }
        connection.session = envelope.event.session
        let asks = envelope.event.name == "PermissionRequest"
        if asks { connection.stage = .asked } else { close(connection) }
        receive(.event(envelope, request: asks ? connection.id : nil))
    }

    // MARK: - Answers

    /// Lets the hook know that the request is taken, so it waits for as long as needed.
    func hold(_ request: String) {
        queue.async { [self] in
            guard let connection = connections[request], connection.stage == .asked else { return }
            if write([0x2B, 0x0A], to: connection) == 2 { connection.stage = .held } else { hasGone(connection) }
        }
    }

    /// What the hook has to print. It must be one line.
    func answer(_ request: String, _ text: String) {
        queue.async { [self] in
            guard let connection = connections[request], connection.stage != .answered else { return }
            if connection.stage != .held || text.isEmpty { return close(connection) }
            connection.stage = .answered
            connection.rest = Array((text + "\n").utf8)[...]
            send(request, until: .now() + Self.patience)
        }
    }

    /// No decision.
    func drop(_ request: String) { answer(request, "") }

    /// A long answer does not fit into the socket at once. The hook takes half a line for none.
    private func send(_ request: String, until end: DispatchTime) {
        guard let connection = connections[request] else { return }
        while !connection.rest.isEmpty {
            let count = write(connection.rest, to: connection)
            if count > 0 {
                connection.rest = connection.rest.dropFirst(count)
            } else if count < 0 && errno == EINTR {
                continue
            } else if count < 0 && errno == EAGAIN && .now() < end {
                queue.asyncAfter(deadline: .now() + .milliseconds(1)) { [weak self] in self?.send(request, until: end) }
                return
            } else {
                return hasGone(connection)
            }
        }
        close(connection)
    }

    private func write(_ bytes: ArraySlice<UInt8>, to connection: Connection) -> Int {
        bytes.withUnsafeBytes { Darwin.write(connection.file, $0.baseAddress, $0.count) }
    }
}
