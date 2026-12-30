import Darwin
import Foundation
import HintCore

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
    }

    struct Limits: Sendable {
        var files = 5000, bytes = 64 << 20, fileBytes = 512 << 10, depth = 12, folders = 20_000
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
        var isComplete = false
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

    func search(_ terms: [String], limit: Int = 6, now: Date = Date()) async -> NoteSearch {
        await onIndex { $0.search(terms, limit: limit, now: now) }
    }

    /// First with the words of the question alone. Those of the one before would only thin them out.
    func search(for question: GateQuestion) async -> NoteSearch {
        let found = await search(question.terms)
        if found.isHit || question.earlierTerms.isEmpty { return found }
        return await search(question.terms + question.earlierTerms)
    }

    /// Before a model has said which words matter.
    func search(forRarest words: [String], now: Date = Date()) async -> NoteSearch {
        await onIndex { $0.search($0.rarest(words), now: now) }
    }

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
            return (old.root, old.isMain, old.size, old.modified) != (file.root, file.isMain, file.size, file.modified)
        }
        read(changed[...], of: files.count, found: walk.found, run)
    }

    private func read(_ files: ArraySlice<NoteFile>, of count: Int, found: Int, _ run: Int) {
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
        if !rest.isEmpty { return queue.async { [rest] in self.read(rest, of: count, found: found, run) } }
        (isReading, hasRead, lookedAt) = (false, true, .now)
        onCount(Count(read: count, found: found, isComplete: true))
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
private final class NoteWalk: @unchecked Sendable {
    private(set) var files: [NoteFile] = []
    var found: Int { seen.count }

    private var places: ArraySlice<HintIndexer.Place>
    private let closed: Set<String>, limits: HintIndexer.Limits
    private var place: HintIndexer.Place?, tree: UnsafeMutablePointer<FTS>?
    private var seen: Set<String> = [], bytes = 0, folders = 0

    init(_ plan: HintIndexer.Plan, _ limits: HintIndexer.Limits) { (places, closed, self.limits) = (plan.places[...], Set(plan.closed), limits) }

    deinit { if let tree { fts_close(tree) } }

    /// True when it is over.
    func goOn(until end: ContinuousClock.Instant) -> Bool {
        var steps = 0
        while true {
            if tree == nil && !open() { return true }
            guard let tree, let entry = fts_read(tree) else {
                tree.map { _ = fts_close($0) }
                tree = nil
                continue
            }
            look(at: entry, in: tree)
            steps += 1
            if folders > limits.folders { return true }
            if steps % 64 == 0 && ContinuousClock.now > end { return false }
        }
    }

    /// The next folder. False when there is none.
    private func open() -> Bool {
        while let next = places.popFirst() {
            guard let root = strdup(next.path) else { continue }
            defer { free(root) }
            var roots = [root, nil]
            tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil)
            place = next
            if tree != nil { return true }
        }
        return false
    }

    private func look(at entry: UnsafeMutablePointer<FTSENT>, in tree: UnsafeMutablePointer<FTS>) {
        let level = Int(entry.pointee.fts_level), kind = Int32(entry.pointee.fts_info)
        guard kind == FTS_D || kind == FTS_F, let info = entry.pointee.fts_statp?.pointee, let place else { return }
        let path = String(cString: entry.pointee.fts_path), name = String(path[(path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex)...])
        let isAway = info.st_flags & UInt32(SF_DATALESS) != 0
        if kind == FTS_D {
            folders += 1
            let isClosed = level > 0 && (HintExclusions.isClosed(folder: name) || closed.contains(path))
            if isClosed || isAway || level >= limits.depth { fts_set(tree, entry, FTS_SKIP) }
            return
        }
        guard !isAway, info.st_size <= limits.fileBytes, HintExclusions.isOpen(file: name), seen.insert(path).inserted else { return }
        if files.count >= limits.files || bytes + Int(info.st_size) > limits.bytes { return }
        bytes += Int(info.st_size)
        let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        files.append(NoteFile(path: path, root: place.path, isMain: place.isMain, size: Int(info.st_size), modified: modified))
    }
}
