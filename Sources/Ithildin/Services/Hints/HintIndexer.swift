import Darwin
import Foundation
import HintCore
import RecorderCore

/// Reads the notes of the chosen folders and looks things up in them. Everything happens on a queue of its own, and in
/// memory only. Links are not followed, and a file that lies in the cloud alone is not fetched.
final class HintIndexer: @unchecked Sendable {
    struct Place: Equatable, Sendable {
        /// Absolute and without links.
        var path: String
        var isMain = false
    }

    struct Plan: Equatable, Sendable {
        /// The main folder first: a file that lies in two of them belongs to the first.
        var places: [Place] = []
        /// Folders that are passed over wherever they are met.
        var closed: [String] = []
        /// The folder of the recordings. Of each finished one the summary is read and nothing else.
        var recordings: String?
    }

    struct Limits: Sendable {
        var files = 5000, bytes = 64 << 20, fileBytes = 512 << 10, depth = 12, folders = 100_000, summaries = 500
        /// Seconds between two looks for changes, and how old the last one may be when a question comes.
        var pause = 300.0, freshness = 30.0
        /// A question that comes while the notes are read for the first time waits this long.
        var patience = 3.0
        /// And this long for a look at what has changed.
        var glance = 0.15
    }

    struct Count: Equatable, Sendable {
        var read = 0
        /// More than `read` when there are too many.
        var found = 0
        /// Folders that nobody has looked into, at least: there are too many.
        var foldersLeft = 0
        var isComplete = false
        /// Something is not read.
        var isCut: Bool { found > read || foldersLeft > 0 }
    }

    /// Of work in one go. A question gets in between.
    private static let slice = Duration.milliseconds(50)

    private let queue = DispatchQueue(label: "ithildin.hints.index", qos: .utility)
    private let limits: Limits
    private let onCount: @Sendable (Count) -> Void

    private let lock = NSLock()
    /// Another number means that the work of the old one is of no use any more.
    private var newest = 0

    // Only on `queue`.
    private var index = NoteIndex(), plan: Plan?
    private var isReading = false, hasRead = false
    private var lookedAt = ContinuousClock.now
    private var held: [Int: () -> Void] = [:], heldCount = 0
    private var told = Count()
    private var clock: (any DispatchSourceTimer)?

    /// `onCount` comes on the queue of the index.
    init(limits: Limits = Limits(), onCount: @escaping @Sendable (Count) -> Void = { _ in }) {
        self.limits = limits
        self.onCount = onCount
    }

    /// Reads the folders, or what is different when it has been started already.
    func start(_ plan: Plan) {
        let run = begin()
        queue.async {
            self.plan = plan
            self.windClock()
            self.look(run)
        }
    }

    /// Forgets everything.
    func stop() {
        _ = begin()
        queue.async {
            self.clock?.cancel()
            (self.clock, self.plan, self.index) = (nil, nil, NoteIndex())
            (self.isReading, self.hasRead) = (false, false)
            self.release()
        }
    }

    deinit { clock?.cancel() }

    func search(_ terms: [String], limit: Int = 6, now: Date = Date(), guessesNames: Bool = false) async -> NoteSearch {
        await onIndex { $0.search(terms, limit: limit, now: now, guessesNames: guessesNames) }
    }

    /// First with the words of the question alone. Those of the one before would only thin them out.
    func search(for question: GateQuestion) async -> NoteSearch {
        let found = await search(question.terms, guessesNames: question.guessesNames)
        if found.isHit || question.earlierTerms.isEmpty { return found }
        return await search(question.terms + question.earlierTerms, guessesNames: question.guessesNames)
    }

    /// Before a model has said which words matter.
    func search(forRarest words: [String], now: Date = Date()) async -> NoteSearch {
        await onIndex { $0.search($0.rarest(words), now: now) }
    }

    /// For what a meeting is about.
    func search(forTopic words: [String], now: Date = Date()) async -> NoteSearch { await onIndex { $0.search(forRareOf: words, now: now) } }

    /// What lies at the top of the folders.
    func topNotes(longest: Int) async -> String { await onIndex { $0.topNotes(longest: longest) } }

    /// The files there are, for the one who looks deeper.
    func listing() async -> String { await onIndex { $0.listing() } }

    private func onIndex<Answer: Sendable>(_ ask: @escaping @Sendable (inout NoteIndex) -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            // Somebody waits for this one, unlike for the reading.
            queue.async(qos: .userInitiated) {
                let answer = { continuation.resume(returning: ask(&self.index)) }
                if self.plan == nil { return answer() }
                if !self.hasRead { return self.hold(answer, for: self.limits.patience) }
                // One that comes while it is being looked at gets what there is.
                if self.isReading || ContinuousClock.now - self.lookedAt <= .seconds(self.limits.freshness) { return answer() }
                self.hold(answer, for: self.limits.glance)
                self.lookAgain()
            }
        }
    }

    // MARK: - Everything here runs on the queue.

    private func windClock() {
        if clock != nil { return }
        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now() + limits.pause, repeating: limits.pause, leeway: .seconds(10))
        clock.setEventHandler { [weak self] in self?.lookAgain() }
        clock.resume()
        self.clock = clock
    }

    private func hold(_ answer: @escaping () -> Void, for seconds: Double) {
        heldCount += 1
        let number = heldCount
        held[number] = answer
        queue.asyncAfter(deadline: .now() + seconds) { self.held.removeValue(forKey: number)?() }
    }

    private func release() {
        let waiting = held.sorted { $0.key < $1.key }.map(\.value)
        held = [:]
        waiting.forEach { $0() }
    }

    private func lookAgain() {
        if isReading { return }
        look(lock.withLock { newest })
    }

    private func look(_ run: Int) {
        guard isCurrent(run), let plan else { return }
        isReading = true
        walk(NoteWalk(plan, limits), run)
    }

    private func walk(_ walk: NoteWalk, _ run: Int) {
        guard isCurrent(run) else { return }
        if !walk.goOn(until: .now + Self.slice) { return queue.async { self.walk(walk, run) } }
        let files = walk.files, known = Set(files.map(\.path))
        for old in index.allFiles where !known.contains(old.path) { index.remove(path: old.path) }
        let changed = files.filter { file in
            guard let old = index.file(at: file.path) else { return true }
            return (old.root, old.isMain, old.isAtTop, old.size, old.modified) != (file.root, file.isMain, file.isAtTop, file.size, file.modified)
        }
        read(changed[...], Count(read: files.count, found: walk.found, foldersLeft: walk.foldersLeft, isComplete: true), run)
    }

    private func read(_ files: ArraySlice<NoteFile>, _ count: Count, _ run: Int) {
        guard isCurrent(run) else { return }
        let end = ContinuousClock.now + Self.slice
        var rest = files
        while var file = rest.popFirst() {
            autoreleasepool {
                // One that cannot be read is remembered too: otherwise it would be tried every time.
                let data = Self.content(of: file.path, atMost: limits.fileBytes) ?? Data()
                let chunks = NoteChunker.chunks(String(data: data, encoding: .utf8) ?? "", isMarkdown: !file.path.lowercased().hasSuffix(".txt"))
                file.title = chunks.first?.headings.first ?? ""
                index.replace(file: file, chunks: chunks)
            }
            if ContinuousClock.now > end { break }
        }
        if !rest.isEmpty { return queue.async { [rest] in self.read(rest, count, run) } }
        (isReading, hasRead, lookedAt) = (false, true, .now)
        if count.isCut && count != told {
            NSLog("Ithildin reads %d of %d notes for the hints, and %d folders or more are left out: there are too many", count.read, count.found, count.foldersLeft)
        }
        told = count
        onCount(count)
        release()
    }

    private func begin() -> Int {
        lock.withLock {
            newest += 1
            return newest
        }
    }

    private func isCurrent(_ run: Int) -> Bool { lock.withLock { newest == run } }

    /// Only of a usual file. It may have become something else since it was found: a link, or a pipe with nobody at its end.
    private static func content(of path: String, atMost most: Int) -> Data? {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if file < 0 { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= most else { return nil }
        // It may be growing: the rest comes with the next look.
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size) + 1), count = 0
        while count < bytes.count {
            let more = bytes.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress.map { $0 + count }, $0.count - count) }
            if more < 0 && errno == EINTR { continue }
            if more < 0 { return nil }
            if more == 0 { break }
            count += more
        }
        return Data(bytes[..<count])
    }
}

/// A walk through the folders that can be interrupted. Used on one queue only.
///
/// Level by level through all places at once: when there is too much, the deepest is left out, and never the notes at the
/// top of a place because something before it holds a lot of code.
private final class NoteWalk: @unchecked Sendable {
    private struct Folder { var path: String, place: Int, level: Int }

    private(set) var files: [NoteFile] = []
    /// Those that are left out too.
    private(set) var found = 0
    /// Folders nobody has looked into, at least.
    private(set) var foldersLeft = 0

    private let places: [HintIndexer.Place], closed: Set<String>, limits: HintIndexer.Limits
    /// For each place, the ones before it that hold it.
    private let around: [[Int]]
    private var devices: [Int: dev_t] = [:]
    private var folders: [Folder], next = 0
    private var seen: Set<String> = [], bytes = 0
    private var recordings: String?

    init(_ plan: HintIndexer.Plan, _ limits: HintIndexer.Limits) {
        (places, closed, self.limits, recordings) = (plan.places, Set(plan.closed), limits, plan.recordings)
        around = plan.places.indices.map { index in (0..<index).filter { ProjectFolder.holds(plan.places[$0].path, plan.places[index].path) } }
        folders = plan.places.enumerated().map { Folder(path: $1.path, place: $0, level: 0) }
    }

    /// True when it is over.
    func goOn(until end: ContinuousClock.Instant) -> Bool {
        if let recordings {
            self.recordings = nil
            addSummaries(of: recordings)
        }
        while next < folders.count {
            if seen.count >= limits.folders {
                foldersLeft = folders.count - next
                return true
            }
            let folder = folders[next]
            next += 1
            // What has been looked at takes no room.
            if next > 4096 && next * 2 > folders.count {
                folders.removeFirst(next)
                next = 0
            }
            autoreleasepool { look(into: folder) }
            if ContinuousClock.now > end { return false }
        }
        return true
    }

    private func look(into folder: Folder) {
        // A folder in two places is met first where it is nearer to the top, so nothing in it is missed.
        guard folder.level < limits.depth, seen.insert(folder.path).inserted else { return }
        var info = stat()
        // Opening one that lies in the cloud alone would fetch it.
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0 else { return }
        if folder.level == 0 { devices[folder.place] = info.st_dev } else if devices[folder.place] != info.st_dev { return }
        guard let list = opendir(folder.path) else { return }
        defer { closedir(list) }
        let owner = owner(of: folder), handle = dirfd(list), front = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        while let entry = readdir(list) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            var kind = Int32(entry.pointee.d_type), known: stat?
            // Not every disk tells.
            if kind == DT_UNKNOWN {
                known = Self.info(name, in: handle)
                kind = switch known.map({ $0.st_mode & S_IFMT }) {
                case S_IFDIR: DT_DIR
                case S_IFREG: DT_REG
                default: DT_UNKNOWN
                }
            }
            if kind == DT_DIR {
                if !HintExclusions.isClosed(folder: name) && !closed.contains(front + name) { folders.append(Folder(path: front + name, place: folder.place, level: folder.level + 1)) }
            } else if kind == DT_REG, HintExclusions.isOpen(file: name), let info = known ?? Self.info(name, in: handle) {
                add(front + name, info, to: owner, isAtTop: folder.level == 0)
            }
        }
    }

    private static func info(_ name: String, in folder: Int32) -> stat? {
        var info = stat()
        return fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? info : nil
    }

    private func add(_ path: String, _ info: stat, to place: HintIndexer.Place, isAtTop: Bool, name: String? = nil) {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0, info.st_size <= limits.fileBytes else { return }
        found += 1
        if files.count >= limits.files || bytes + Int(info.st_size) > limits.bytes { return }
        bytes += Int(info.st_size)
        let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        files.append(NoteFile(path: path, root: place.path, isMain: place.isMain, isAtTop: isAtTop, size: Int(info.st_size), modified: modified, name: name))
    }

    /// The folder is closed for the walk itself. One that is still being recorded has no end in its manifest.
    private func addSummaries(of root: String) {
        for folder in SessionStore.sessionFolders(in: URL(fileURLWithPath: root, isDirectory: true)).prefix(limits.summaries) {
            var info = stat()
            let path = folder.path + "/" + SessionStore.summaryFile
            guard lstat(path, &info) == 0, SessionStore.manifest(in: folder)?.endedAt != nil else { continue }
            add(path, info, to: HintIndexer.Place(path: root), isAtTop: false, name: folder.lastPathComponent)
        }
    }

    /// What lies in two places belongs to the first one that gets there.
    private func owner(of folder: Folder) -> HintIndexer.Place {
        let first = around[folder.place].first { index in
            guard devices[index] == devices[folder.place] else { return false }
            var path = places[index].path
            let inner = folder.path.dropFirst(path.count).split(separator: "/")
            return inner.count < limits.depth && inner.allSatisfy { name in
                path += (path.hasSuffix("/") ? "" : "/") + name
                return !HintExclusions.isClosed(folder: String(name)) && !closed.contains(path)
            }
        }
        return places[first ?? folder.place]
    }
}
