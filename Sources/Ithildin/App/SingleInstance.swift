import Darwin
import Foundation

/// One Ithildin for one home folder. The system frees the lock however the process ends, so nothing is left behind by a
/// crash. Whoever comes second adds a byte to the file, and the first one shows its settings.
@MainActor
final class SingleInstance {
    enum Claim {
        case ours(SingleInstance)
        /// Another one runs already and has been told.
        case taken
        /// It cannot be told. Better a second one than none at all.
        case unclear(any Error)
    }

    private let file: Int32
    /// How long the file was before the lock was asked for: a call that comes before `watch` is not lost.
    private var length: off_t
    private var source: (any DispatchSourceFileSystemObject)?

    private init(file: Int32, length: off_t) { (self.file, self.length) = (file, length) }

    isolated deinit {
        if let source { source.cancel() } else { close(file) }
    }

    static func claim(home: URL) -> Claim {
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return .unclear(error)
        }
        // Programs the app starts must not keep the lock after the app has gone.
        let file = open(home.appendingPathComponent("instance.lock").path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        if file < 0 { return .unclear(POSIXError(.init(rawValue: errno) ?? .EIO)) }
        let before = size(of: file)
        if flock(file, LOCK_EX | LOCK_NB) == 0 { return .ours(SingleInstance(file: file, length: before)) }
        let problem = errno
        defer { close(file) }
        guard problem == EWOULDBLOCK else { return .unclear(POSIXError(.init(rawValue: problem) ?? .EIO)) }
        _ = write(file, "\n", 1)
        return .taken
    }

    /// `onCall`: somebody has tried to start another one.
    func watch(_ onCall: @escaping @MainActor () -> Void) {
        let file = file, source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .extend], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.look(onCall) } }
        source.setCancelHandler { close(file) }
        self.source = source
        source.resume()
        look(onCall)
    }

    private func look(_ onCall: () -> Void) {
        let now = Self.size(of: file)
        if now == length { return }
        length = now
        onCall()
    }

    private static func size(of file: Int32) -> off_t {
        var info = stat()
        return fstat(file, &info) == 0 ? info.st_size : 0
    }
}
