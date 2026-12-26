import Darwin
import Foundation

/// One Ithildin for one home folder. The system frees the lock however the process ends, so nothing is left behind by a
/// crash. Whoever comes second adds a byte to the file. The first one empties the file and shows its settings.
@MainActor
final class SingleInstance {
    enum Claim {
        case ours(SingleInstance)
        /// Another one runs already. `hasAnswered`: it shows its settings.
        case taken(hasAnswered: Bool)
        /// It cannot be told. Better a second one than none at all.
        case unclear(any Error)
    }

    private let file: Int32
    private var source: (any DispatchSourceFileSystemObject)?
    private var isLeaving = false

    private nonisolated init(file: Int32) { self.file = file }

    isolated deinit {
        if let source { source.cancel() } else { close(file) }
    }

    /// Waits for `patience` seconds at most: the other one may just be quitting, then it gives no answer but frees the lock.
    nonisolated static func claim(home: URL, patience: TimeInterval = 2) -> Claim {
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return .unclear(error)
        }
        // Programs the app starts must not keep the lock after the app has gone.
        let file = open(home.appendingPathComponent("instance.lock").path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        if file < 0 { return .unclear(POSIXError(.init(rawValue: errno) ?? .EIO)) }
        let end = Date().addingTimeInterval(patience)
        var hasCalled = false
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            let problem = errno
            if problem != EWOULDBLOCK {
                close(file)
                return .unclear(POSIXError(.init(rawValue: problem) ?? .EIO))
            }
            if !hasCalled { hasCalled = write(file, "\n", 1) == 1 }
            let hasAnswered = hasCalled && size(of: file) == 0
            if hasAnswered || Date() > end {
                close(file)
                return .taken(hasAnswered: hasAnswered)
            }
            usleep(20_000)
        }
        // What nobody has answered was meant for the one before.
        ftruncate(file, 0)
        return .ours(SingleInstance(file: file))
    }

    /// `onCall`: somebody has tried to start another one.
    func watch(_ onCall: @escaping @MainActor () -> Void) {
        let file = file, source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .extend], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.look(onCall) } }
        source.setCancelHandler { close(file) }
        self.source = source
        source.resume()
        // It may have been called already.
        look(onCall)
    }

    /// The app quits. The lock stays until the end of the process, but whoever calls now has to start by himself.
    func leave() { isLeaving = true }

    private func look(_ onCall: () -> Void) {
        if isLeaving || Self.size(of: file) == 0 { return }
        ftruncate(file, 0)
        onCall()
    }

    private nonisolated static func size(of file: Int32) -> off_t {
        var info = stat()
        return fstat(file, &info) == 0 ? info.st_size : 0
    }
}
