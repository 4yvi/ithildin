import Darwin
import Foundation

/// A program that runs beside the app for long and talks to it through pipes. It gets 0 as its input, 1 and 2 as its
/// outputs, and nothing else of this app. It has a group of its own, so whatever it starts goes together with it.
///
/// Writing never blocks and never ends the app, whatever has become of the child. The object stays until the child is gone,
/// so whoever has started one also has to `stop()` it.
final class ChildProcess: @unchecked Sendable {
    struct Launch: Sendable {
        var program: URL
        var arguments: [String] = []
        /// All of it. Nothing is taken over from the app.
        var environment: [String: String] = [:]
        var folder: URL?
        var quality = DispatchQoS.QoSClass.userInitiated
        /// Bytes that may wait for a child that does not read.
        var mostWaiting = 4_000_000
    }

    struct End: Equatable, Sendable {
        /// The exit code. Nil when a signal has ended it, and like the signal when nobody can tell any more.
        var code: Int32?
        var signal: Int32?
        /// The end of what it has said on its standard error.
        var complaint: String

        var lastLine: String { String((complaint.split(whereSeparator: \.isNewline).last ?? "").prefix(300)) }
    }

    enum Problem: LocalizedError {
        case notStarted(String)
        var errorDescription: String? { switch self { case .notStarted(let why): "A helper does not start: \(why)" } }
    }

    /// The shell becomes the program, so the program is our own child and leads the group. What stays of the shell waits for
    /// the end of the lifeline, which comes however the app ends, and then ends the whole group. A polite signal is not for it.
    static let script = """
    ( trap '' TERM INT HUP; /bin/cat <&3 >/dev/null; kill -9 -- -$$ ) </dev/null >/dev/null 2>&1 &
    exec "$0" "$@" 3<&-
    """

    /// After its input has closed, and after SIGTERM.
    static let patience = (politely: 1.5, firmly: 1.0)
    /// Something that has left the group may hold the outputs open. Nobody waits for it longer than this.
    private static let lastWords = 0.5
    private static let longestComplaint = 4096, longestLine = 8_000_000

    let identifier: pid_t
    private let mostWaiting: Int
    private let onLine: @Sendable (Data) -> Void, onEnd: @Sendable (End) -> Void

    private let input = DispatchQueue(label: "ithildin.child.input", qos: .userInitiated)
    private let output = DispatchQueue(label: "ithildin.child.output", qos: .userInitiated)

    /// What any thread may look at.
    private let lock = NSLock()
    private var isReaped = false, isStopping = false, acceptsInput = true
    private var waiting = 0

    // Only on `input`.
    private var inputFile: Int32
    private var pieces: [Data] = []
    /// How much of the first piece the child has already.
    private var written = 0
    /// Tells when the child has made room. Asleep while there is nothing to write.
    private var room: (any DispatchSourceWrite)?
    private var isAwake = false, closesWhenWritten = false

    // Only on `output`.
    private var lifeline: Int32
    private var readers: [Int32: any DispatchSourceRead] = [:]
    private var line = Data(), complaint = Data()
    private var exit: (any DispatchSourceProcess)?
    private var status: Int32?
    /// Somebody else has waited for the child: how it has ended is not known.
    private var isUnknown = false
    private var hasEnded = false

    /// `onLine`: a line of its standard output without the end of the line. `onEnd` comes once, after the last line. Both
    /// come on a thread of their own, one after another.
    init(_ launch: Launch, onLine: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable (End) -> Void) throws {
        (self.onLine, self.onEnd, mostWaiting) = (onLine, onEnd, launch.mostWaiting)
        var open: [Int32] = []
        func pipe() throws -> (read: Int32, write: Int32) {
            let ends = try Self.pipe()
            open += [ends.read, ends.write]
            return ends
        }
        do {
            let input = try pipe(), output = try pipe(), complaints = try pipe(), lifeline = try pipe()
            identifier = try Self.spawn(launch, files: [input.read, output.write, complaints.write, lifeline.read])
            [input.read, output.write, complaints.write, lifeline.read].forEach { close($0) }
            for file in [input.write, output.read, complaints.read] { _ = fcntl(file, F_SETFL, fcntl(file, F_GETFL) | O_NONBLOCK) }
            // Without this the first write after the end of the child ends the app.
            for file in [input.write, lifeline.write] { _ = fcntl(file, F_SETNOSIGPIPE, 1) }
            (inputFile, self.lifeline) = (input.write, lifeline.write)
            self.input.async { self.prepareInput() }
            self.output.async { self.watch(output: output.read, complaints: complaints.read) }
        } catch {
            open.forEach { close($0) }
            throw error
        }
    }

    var isRunning: Bool { lock.withLock { !isReaped } }

    // MARK: - Its input

    /// Leaves the data for the child and returns at once. All of it arrives or nothing: false when too much waits already, or
    /// when nobody reads any more. `isUrgent`: a few bytes that must not get lost, however much waits before them.
    @discardableResult
    func write(_ data: Data, isUrgent: Bool = false) -> Bool {
        let isTaken = lock.withLock {
            guard acceptsInput, isUrgent || waiting + data.count <= mostWaiting else { return false }
            waiting += data.count
            return true
        }
        if isTaken {
            input.async {
                if self.inputFile < 0 { return }
                self.pieces.append(data)
                // Otherwise it goes on when there is room.
                if !self.isAwake { self.pump() }
            }
        }
        return isTaken
    }

    /// Bytes the child has not taken yet.
    var waitingBytes: Int { lock.withLock { waiting } }

    /// The child sees the end of its input after everything that has been written.
    func closeInput() {
        lock.withLock { acceptsInput = false }
        input.async {
            self.closesWhenWritten = true
            if self.pieces.isEmpty { self.closeFile() }
        }
    }

    private func prepareInput() {
        let file = inputFile, source = DispatchSource.makeWriteSource(fileDescriptor: file, queue: input)
        source.setEventHandler { [weak self] in self?.pump() }
        // Not under a source that still looks at it.
        source.setCancelHandler { close(file) }
        room = source
    }

    private func pump() {
        while let piece = pieces.first {
            let count = piece.withUnsafeBytes { bytes in
                bytes.isEmpty ? 0 : Darwin.write(inputFile, bytes.baseAddress! + written, bytes.count - written)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return errno == EAGAIN ? listenForRoom(true) : closeFile()
            }
            written += count
            lock.withLock { waiting -= count }
            if written == piece.count {
                pieces.removeFirst()
                written = 0
            }
        }
        listenForRoom(false)
        if closesWhenWritten { closeFile() }
    }

    private func listenForRoom(_ isOn: Bool) {
        if isOn == isAwake { return }
        isAwake = isOn
        if isOn { room?.resume() } else { room?.suspend() }
    }

    private func closeFile() {
        lock.withLock { (acceptsInput, waiting) = (false, 0) }
        (pieces, written) = ([], 0)
        if inputFile < 0 { return }
        inputFile = -1
        // One that sleeps would never tell that it is over.
        listenForRoom(true)
        room?.cancel()
        room = nil
    }

    // MARK: - Its end

    /// Returns at once. The child first sees the end of its input, then come SIGTERM and SIGKILL for the whole group.
    func stop() {
        let isFirst = lock.withLock {
            defer { (isStopping, acceptsInput) = (true, false) }
            return !isStopping
        }
        guard isFirst else { return }
        input.async { self.closeFile() }
        let timer = DispatchQueue.global(qos: .userInitiated), patience = Self.patience
        timer.asyncAfter(deadline: .now() + patience.politely) { self.signal(SIGTERM) }
        timer.asyncAfter(deadline: .now() + patience.politely + patience.firmly) { self.signal(SIGKILL) }
    }

    /// The app quits: nobody waits, the whole group is ended at once.
    func stopNow() {
        lock.withLock { (isStopping, acceptsInput) = (true, false) }
        signal(SIGKILL)
        input.async { self.closeFile() }
    }

    /// What the end of the app does to it, however that comes. For tests.
    func cutLifeline() { output.async { self.closeLifeline() } }

    /// Once the child has been waited for, its number may belong to somebody else.
    private func signal(_ signal: Int32) { lock.withLock { if !isReaped { kill(-identifier, signal) } } }

    // MARK: - Everything here runs on `output`.

    private func watch(output: Int32, complaints: Int32) {
        read(output) { self.said($0) }
        read(complaints) { self.complaint = Data((self.complaint + $0).suffix(Self.longestComplaint)) }
        let source = DispatchSource.makeProcessSource(identifier: identifier, eventMask: .exit, queue: self.output)
        // Holds this object until the child is gone.
        source.setEventHandler { self.reap() }
        source.resume()
        exit = source
    }

    private func read(_ file: Int32, _ take: @escaping (Data) -> Void) {
        let source = DispatchSource.makeReadSource(fileDescriptor: file, queue: output)
        source.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(file, &bytes, bytes.count)
            if count > 0 { return take(Data(bytes[..<count])) }
            if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
            self.readers.removeValue(forKey: file)?.cancel()
            self.finishIfOver()
        }
        source.setCancelHandler { close(file) }
        readers[file] = source
        source.resume()
    }

    private func said(_ data: Data) {
        var rest = data[...]
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            onLine(line + rest[..<end])
            line = Data()
            rest = rest[(end + 1)...]
        }
        line += rest
        // No line of a sane program.
        if line.count > Self.longestLine {
            line = Data()
            stop()
        }
    }

    private func reap() {
        if status != nil { return }
        var status: Int32 = 0
        let found = lock.withLock {
            let found = waitpid(identifier, &status, WNOHANG)
            if found < 0 && errno == EINTR { return pid_t(0) }
            if found != 0 { isReaped = true }
            return found
        }
        // The news of the end may come a moment before the end.
        guard found != 0 else { return output.asyncAfter(deadline: .now() + 0.01) { self.reap() } }
        (self.status, isUnknown) = (status, found < 0)
        exit?.cancel()
        exit = nil
        // The rest of the group goes now.
        closeLifeline()
        input.async { self.closeFile() }
        output.asyncAfter(deadline: .now() + Self.lastWords) {
            self.readers.values.forEach { $0.cancel() }
            self.readers = [:]
            self.finishIfOver()
        }
        finishIfOver()
    }

    private func closeLifeline() {
        if lifeline >= 0 { close(lifeline) }
        lifeline = -1
    }

    private func finishIfOver() {
        guard let status, readers.isEmpty, !hasEnded else { return }
        hasEnded = true
        if !line.isEmpty { onLine(line) }
        // The cut may have gone through the middle of a letter.
        let whole = complaint.drop { $0 & 0xc0 == 0x80 }, signal = status & 0x7f
        onEnd(End(
            code: signal == 0 && !isUnknown ? (status >> 8) & 0xff : nil, signal: signal == 0 ? nil : signal,
            complaint: String(decoding: whole, as: UTF8.self)
        ))
    }

    // MARK: - Starting

    /// Both ends above the numbers the child knows, so that none is written over while they are handed out.
    private static func pipe() throws -> (read: Int32, write: Int32) {
        var low: [Int32] = [-1, -1]
        guard Darwin.pipe(&low) == 0 else { throw Problem.notStarted(String(cString: strerror(errno))) }
        let ends = low.map { fcntl($0, F_DUPFD_CLOEXEC, 10) }
        low.forEach { close($0) }
        guard ends.allSatisfy({ $0 >= 0 }) else {
            ends.filter { $0 >= 0 }.forEach { close($0) }
            throw Problem.notStarted("too many open files")
        }
        return (ends[0], ends[1])
    }

    /// `files` become 0, 1, 2 and 3 of the child. All others are closed there, the lifelines of its neighbours too.
    private static func spawn(_ launch: Launch, files: [Int32]) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        for (number, file) in files.enumerated() { posix_spawn_file_actions_adddup2(&actions, file, Int32(number)) }
        if let folder = launch.folder { posix_spawn_file_actions_addchdir(&actions, folder.path) }
        // The threads of Dispatch hold signals back, and a child would inherit that: it could not be told to leave.
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        ))
        // Refused for what is above the usual. Then it stays the usual.
        posix_spawnattr_set_qos_class_np(&attributes, launch.quality.rawValue)

        var arguments = (["/bin/sh", "-c", script, launch.program.path] + launch.arguments).map { strdup($0) } + [nil]
        var environment = launch.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        var pid: pid_t = 0
        let problem = posix_spawn(&pid, "/bin/sh", &actions, &attributes, &arguments, &environment)
        if problem != 0 { throw Problem.notStarted(String(cString: strerror(problem))) }
        return pid
    }
}
