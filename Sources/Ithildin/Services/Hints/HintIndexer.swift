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
        var files = 5000, bytes = 64 << 20, fileBytes = 512 << 10, depth = 12
        /// Seconds between two looks for changes, and how old the last one may be when a question comes.
        var pause = 300.0, freshness = 30.0
        /// A question that comes while the notes are read for the first time waits this long.
        var patience = 3.0
    }

    struct Count: Equatable, Sendable {
        var read = 0
        /// More than `read` when there are too many.
        var found = 0
        var isComplete = false
    }

    private let queue = DispatchQueue(label: "ithildin.hints.index", qos: .utility)
    private let limits: Limits
    private let onCount: @Sendable (Count) -> Void

    private let lock = NSLock()
    /// Another number means that the work of the old one is of no use any more.
    private var newest = 0

    // Only on `queue`.
    private var index = NoteIndex(), plan: Plan?
    private var isReading = false, hasRead = false
    private var lookedAt = ContinuousClock.now, lookTook = Duration.zero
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

    /// The files there are, for the one who looks deeper.
    func listing() async -> String { await onIndex { $0.listing() } }

    private func onIndex<Answer: Sendable>(_ ask: @escaping @Sendable (inout NoteIndex) -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            // Somebody waits for this one, unlike for the reading.
            queue.async(qos: .userInitiated) {
                let answer = { continuation.resume(returning: ask(&self.index)) }
                if self.plan == nil { return answer() }
                if !self.hasRead { return self.hold(answer) }
                let isOld = ContinuousClock.now - self.lookedAt > .seconds(self.limits.freshness)
                // Where a look takes long the answer comes first.
                if isOld && self.lookTook < .milliseconds(300) { self.lookAgain() }
                answer()
                if isOld { self.lookAgain() }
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

    private func hold(_ answer: @escaping () -> Void) {
        heldCount += 1
        let number = heldCount
        held[number] = answer
        queue.asyncAfter(deadline: .now() + limits.patience) { self.held.removeValue(forKey: number)?() }
    }

    private func release() {
        let waiting = held.sorted { $0.key < $1.key }.map(\.value)
        held = [:]
        waiting.forEach { $0() }
    }

    private func lookAgain() {
        if isReading || ContinuousClock.now - lookedAt < .seconds(1) { return }
        look(lock.withLock { newest })
    }

    private func look(_ run: Int) {
        guard isCurrent(run), let plan else { return }
        isReading = true
        let began = ContinuousClock.now
        guard let (files, found) = walk(plan, run) else { return }
        let known = Set(files.map(\.path))
        for old in index.allFiles where !known.contains(old.path) { index.remove(path: old.path) }
        let changed = files.filter { file in
            guard let old = index.file(at: file.path) else { return true }
            return (old.root, old.isMain, old.size, old.modified) != (file.root, file.isMain, file.size, file.modified)
        }
        lookTook = ContinuousClock.now - began
        read(changed[...], of: files.count, found: found, run)
    }

    /// A little at a time, so that a question gets in between.
    private func read(_ files: ArraySlice<NoteFile>, of count: Int, found: Int, _ run: Int) {
        guard isCurrent(run) else { return }
        let end = ContinuousClock.now + .milliseconds(50)
        var rest = files
        while var file = rest.popFirst() {
            autoreleasepool {
                // One that cannot be read is remembered too: otherwise it would be tried every time.
                let data = (try? Data(contentsOf: URL(fileURLWithPath: file.path))) ?? Data()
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

    /// Nil when it is not wanted any more.
    private func walk(_ plan: Plan, _ run: Int) -> (files: [NoteFile], found: Int)? {
        var files: [NoteFile] = [], seen: Set<String> = [], bytes = 0, steps = 0
        for place in plan.places {
            guard let root = strdup(place.path) else { continue }
            defer { free(root) }
            var roots = [root, nil]
            guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { continue }
            defer { fts_close(tree) }
            while let entry = fts_read(tree) {
                steps += 1
                if steps % 256 == 0 && !isCurrent(run) { return nil }
                let level = Int(entry.pointee.fts_level), kind = Int32(entry.pointee.fts_info)
                guard kind == FTS_D || kind == FTS_F, let info = entry.pointee.fts_statp?.pointee else { continue }
                let path = String(cString: entry.pointee.fts_path), name = String(path[(path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex)...])
                let isAway = info.st_flags & UInt32(SF_DATALESS) != 0
                if kind == FTS_D {
                    let isClosed = level > 0 && (HintExclusions.isClosed(folder: name) || plan.closed.contains(path))
                    if isClosed || isAway || level >= limits.depth { fts_set(tree, entry, FTS_SKIP) }
                    continue
                }
                guard !isAway, info.st_size <= limits.fileBytes, HintExclusions.isOpen(file: name), seen.insert(path).inserted else { continue }
                if files.count >= limits.files || bytes + Int(info.st_size) > limits.bytes { continue }
                bytes += Int(info.st_size)
                let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
                files.append(NoteFile(path: path, root: place.path, isMain: place.isMain, size: Int(info.st_size), modified: modified))
            }
        }
        return (files, seen.count)
    }
}
