import Foundation
import RecorderCore

// Temporary: shows when real programs take and let go of the sound, to choose the delays of `CallWatch`. To take it away,
// delete this file and every line that names it.

/// What the programs of calls do with the sound, one line for each change. No other programs, no titles, no devices.
final class CallLog: @unchecked Sendable {
    static let limit = 256 * 1024
    private let url: URL
    private let queue = DispatchQueue(label: "ithildin.call-log", qos: .utility)
    /// Only on the queue.
    private var known: [String: String] = [:]
    private lazy var time: DateFormatter = {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return time
    }()

    init(home: URL) { url = home.appendingPathComponent("call-signals.log") }

    func note(_ event: String) {
        let now = Date()
        queue.async { self.write(event, at: now) }
    }

    func note(_ snapshot: AudioSnapshot) {
        let now = Date()
        queue.async { self.compare(snapshot, at: now) }
    }

    /// Everything so far is in the file.
    func settle() { queue.sync {} }

    private func compare(_ snapshot: AudioSnapshot, at now: Date) {
        var uses: [String: (input: Bool, output: Bool)] = [:]
        for process in snapshot.processes {
            guard let app = CallApps.app(ofProcess: process.bundleID) ?? CallApps.app(ofProcess: process.parentBundleID),
                  snapshot.runningApps.contains(app) else { continue }
            let use = uses[app] ?? (false, false)
            uses[app] = (use.input || process.usesInput, use.output || process.usesOutput)
        }
        for app in Set(uses.keys).union(known.keys).sorted() {
            let use = uses[app]
            let line = "\(app) processes=\(use == nil ? 0 : 1) input=\(use?.input == true ? 1 : 0) output=\(use?.output == true ? 1 : 0)"
            if known[app] == line { continue }
            known[app] = line
            write(line, at: now)
        }
    }

    private func write(_ text: String, at now: Date) {
        let file = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
        guard file >= 0 else { return }
        defer { close(file) }
        let line = Data("\(time.string(from: now)) \(text)\n".utf8)
        var facts = stat()
        guard fstat(file, &facts) == 0, Int(facts.st_size) + line.count <= Self.limit else { return }
        fchmod(file, 0o600)
        _ = line.withUnsafeBytes { Darwin.write(file, $0.baseAddress, $0.count) }
    }
}
