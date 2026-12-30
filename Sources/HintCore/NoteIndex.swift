import Foundation

/// A file the index has read.
public struct NoteFile: Equatable, Sendable {
    public let path: String
    /// Under which it is shown and found. Usually that of the file.
    public let name: String
    /// The chosen folder it was found in.
    public var root: String
    /// Of the main folder.
    public var isMain: Bool
    /// Right in a chosen folder, where the registers and plans lie.
    public var isAtTop: Bool
    public var size: Int
    public let modified: Date
    /// The day in its name, such as `2026-12-26-plan.md`, or when it was changed.
    public let day: Date
    /// Its first heading.
    public var title: String

    public init(path: String, root: String, isMain: Bool = false, isAtTop: Bool = false, size: Int = 0, modified: Date, title: String = "", name: String? = nil) {
        self.path = path
        self.name = name ?? String(path[(path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex)...])
        day = Self.day(in: self.name) ?? modified
        self.root = root
        self.isMain = isMain
        self.isAtTop = isAtTop
        self.size = size
        self.modified = modified
        self.title = title
    }

    /// With the name of its folder in front, but without what is above that.
    public var shownPath: String {
        let above = root.lastIndex(of: "/").map { root.index(after: $0) } ?? root.startIndex
        return path.hasPrefix(root) ? String(path.dropFirst(root.distance(from: root.startIndex, to: above))) : name
    }

    private static let calendar = Calendar(identifier: .gregorian)

    private static func day(in name: String) -> Date? {
        guard let found = name.firstMatch(of: /(20\d\d)-(\d\d)-(\d\d)/), let year = Int(found.1), let month = Int(found.2), let day = Int(found.3),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    /// "2026-12-26"
    var isoDay: String { day.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }

    /// "TASKS.md, 26 December", with the year if it is another one.
    public func label(isRussian: Bool, now: Date) -> String {
        let format = DateFormatter(), calendar = Self.calendar
        format.calendar = calendar
        format.locale = Locale(identifier: isRussian ? "ru_RU" : "en_GB")
        format.dateFormat = calendar.component(.year, from: day) == calendar.component(.year, from: now) ? "d MMMM" : "d MMMM yyyy"
        return "\(name), \(format.string(from: day))"
    }
}

public struct NoteHit: Equatable, Sendable {
    public var file: NoteFile
    public var chunk: NoteChunk
    public var score: Double
    /// How many of the words asked for are in it.
    public var found: Int

    public init(file: NoteFile, chunk: NoteChunk, score: Double = 1, found: Int = 1) {
        self.file = file
        self.chunk = chunk
        self.score = score
        self.found = found
    }
}

public struct NoteSearch: Equatable, Sendable {
    /// The best first.
    public var hits: [NoteHit]
    /// Different words that were asked for.
    public var asked: Int
    /// A file was asked for by its name, and here it is.
    public var isNamed: Bool

    public init(hits: [NoteHit] = [], asked: Int = 0, isNamed: Bool = false) {
        self.hits = hits
        self.asked = asked
        self.isNamed = isNamed
    }

    /// The share of the words that one piece holds at most.
    public var coverage: Double { asked == 0 ? 0 : Double(hits.map(\.found).max() ?? 0) / Double(asked) }
    /// Enough of them together to be an answer: half, and at least two if there are two.
    public var isHit: Bool { isNamed || asked > 0 && coverage >= 0.5 && (hits.map(\.found).max() ?? 0) >= min(2, asked) }
}

/// The notes in memory, looked through by BM25. Nothing of it is ever written to the disk.
public struct NoteIndex: Sendable {
    private struct Posting { var chunk: UInt32, count: UInt16 }
    private struct Kept { var file: Int32, length: Int32, chunk: NoteChunk }
    /// A word that is looked for, and the stems that stand for it.
    private struct Asked { var stem: String, stems: [Int32] }

    /// A word as it is written to the number of its stem, -1 for one that says nothing. Saves most of the stemming.
    private var words: [String: Int32] = [:]
    private var stems: [String: Int32] = [:]
    /// By the number of the stem.
    private var postings: [[Posting]] = []
    /// Nil where a file has gone or was read anew.
    private var chunks: [Kept?] = []
    private var files: [NoteFile?] = []
    /// Places in `files` that nobody needs any more.
    private var spare: [Int32] = []
    private var places: [String: (file: Int32, chunks: Range<Int>)] = [:]
    private var living = 0, length = 0
    /// In the order of the alphabet, for looking by a beginning. Out of date when words have been added.
    private var alphabet: [String] = []

    static let steepness = 1.2, evenness = 0.75, titleCount = 2, longestBeginning = 5, mostAlike = 50, mostOfFile = 2
    /// A word is rare when at most one piece of so many has it.
    static let rare = 60
    static let mostOfNamed = 3
    /// Letters of a word that may stand for a longer name.
    static let longGuess = 5

    public init() {}

    public var fileCount: Int { places.count }
    public var allFiles: [NoteFile] { files.compactMap(\.self) }

    public func file(at path: String) -> NoteFile? { places[path].flatMap { files[Int($0.file)] } }

    // MARK: - Filling

    public mutating func replace(file: NoteFile, chunks new: [NoteChunk]) {
        remove(path: file.path)
        let number = spare.popLast() ?? Int32(files.count), first = chunks.count
        if Int(number) == files.count { files.append(file) } else { files[Int(number)] = file }
        let name = Stemmer.words(file.name)
        for chunk in new {
            var counts: [Int32: UInt16] = [:], length = 0
            func count(_ words: [String], by weight: UInt16) {
                for word in words {
                    let stem = stem(of: word)
                    if stem < 0 { continue }
                    counts[stem] = min((counts[stem] ?? 0) + weight, 1000)
                    length += 1
                }
            }
            count(Stemmer.words(chunk.text), by: 1)
            count(chunk.headings.flatMap(Stemmer.words) + name, by: UInt16(Self.titleCount))
            let at = UInt32(chunks.count)
            for (stem, count) in counts { postings[Int(stem)].append(Posting(chunk: at, count: count)) }
            chunks.append(Kept(file: number, length: Int32(length), chunk: chunk))
            self.length += length
        }
        living += new.count
        places[file.path] = (number, first..<chunks.count)
    }

    public mutating func remove(path: String) {
        guard let place = places.removeValue(forKey: path) else { return }
        files[Int(place.file)] = nil
        spare.append(place.file)
        for index in place.chunks {
            length -= Int(chunks[index]?.length ?? 0)
            chunks[index] = nil
        }
        living -= place.chunks.count
        if chunks.count > 1000 && living < chunks.count / 2 { compact() }
    }

    private mutating func stem(of word: String) -> Int32 {
        if let known = words[word] { return known }
        guard let stem = Stemmer.term(word) else {
            words[word] = -1
            return -1
        }
        let number = stems[stem] ?? Int32(postings.count)
        if Int(number) == postings.count {
            stems[stem] = number
            postings.append([])
        }
        words[word] = number
        return number
    }

    /// Lets go of what stands for files that are gone.
    private mutating func compact() {
        var moved = [UInt32?](repeating: nil, count: chunks.count), kept: [Kept?] = []
        for (index, chunk) in chunks.enumerated() where chunk != nil {
            moved[index] = UInt32(kept.count)
            kept.append(chunk)
        }
        for (path, place) in places {
            let first = place.chunks.isEmpty ? 0 : Int(moved[place.chunks.lowerBound] ?? 0)
            places[path] = (place.file, first..<first + place.chunks.count)
        }
        for stem in postings.indices {
            postings[stem] = postings[stem].compactMap { old in moved[Int(old.chunk)].map { Posting(chunk: $0, count: old.count) } }
        }
        chunks = kept
    }

    // MARK: - Looking

    /// Those of the words that the fewest pieces have, also those that none has: a question about something else must not
    /// look like one about the notes.
    public func rarest(_ words: [String], most: Int = 6) -> [String] {
        let counts = words.map { word in (word: word, count: Stemmer.term(word).flatMap { stems[$0] }.map { postings[Int($0)].count } ?? 0) }
        return counts.sorted { $0.count < $1.count }.prefix(most).map(\.word)
    }

    /// Not a constant function: it puts the words in order when new ones have come. `guessesNames`: a name written by ear may be
    /// the beginning of the real one, "монго" that of mongodb.
    public mutating func search(_ terms: [String], limit: Int = 6, now: Date, guessesNames: Bool = false) -> NoteSearch {
        sortWords()
        return search(asked(terms.flatMap(Stemmer.words), guessesNames), named: named(terms), limit: limit, now: now)
    }

    /// By those of the words that only a few pieces have: what everything is about says nothing about the topic.
    public mutating func search(forRareOf words: [String], limit: Int = 5, now: Date) -> NoteSearch {
        sortWords()
        // Of a few notes nothing would be rare.
        let most = max(living / Self.rare, 2)
        let rare = asked(words, true).filter { word in
            var pieces: Set<UInt32> = []
            for stem in word.stems {
                for posting in postings[Int(stem)] where chunks[Int(posting.chunk)] != nil {
                    pieces.insert(posting.chunk)
                    if pieces.count > most { return false }
                }
            }
            return !pieces.isEmpty
        }
        return search(rare, named: [], limit: limit, now: now)
    }

    private mutating func sortWords() { if alphabet.count != stems.count { alphabet = stems.keys.sorted() } }

    private func asked(_ words: [String], _ guessesNames: Bool) -> [Asked] {
        var asked: [Asked] = []
        for word in words {
            guard let stem = Stemmer.term(word) else { continue }
            var one = Asked(stem: stem, stems: alike(stem))
            // A name or a key in Latin letters is often written down in Cyrillic ones.
            if !one.stems.contains(where: isLiving) {
                let spellings = (LatinLetters.spellings(of: word) + LatinLetters.spellings(of: stem)).compactMap(Stemmer.term)
                if let whole = spellings.lazy.compactMap({ name in stems[name].map { Asked(stem: name, stems: [$0]) } }).first(where: { isLiving($0.stems[0]) }) {
                    one = whole
                } else if guessesNames && word.count(where: \.isLetter) >= Self.longGuess {
                    let longer = spellings.lazy.filter { $0.count >= LatinLetters.shortest }.map { Asked(stem: $0, stems: beginning(with: $0)) }
                    one = longer.first { $0.stems.contains(where: isLiving) } ?? one
                }
            }
            if !asked.contains(where: { $0.stem == one.stem }) { asked.append(one) }
        }
        return asked
    }

    /// The files that are asked for by their names, "TASKS.md" or "moon/TASKS.md".
    private func named(_ terms: [String]) -> [NoteFile] {
        let names = terms.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { name in HintExclusions.extensions.contains { name.hasSuffix("." + $0) } }
        if names.isEmpty { return [] }
        let found = allFiles.filter { file in
            let path = "/" + file.shownPath.lowercased()
            return names.contains { path.hasSuffix("/" + $0) }
        }
        return Array(found.sorted { ($0.isMain ? 1 : 0, $0.isAtTop ? 1 : 0, $0.modified) > ($1.isMain ? 1 : 0, $1.isAtTop ? 1 : 0, $1.modified) }.prefix(2))
    }

    private func search(_ asked: [Asked], named: [NoteFile], limit: Int, now: Date) -> NoteSearch {
        if asked.isEmpty || living == 0 { return NoteSearch(asked: asked.count) }

        let usual = max(Double(length) / Double(living), 1)
        var scores: [UInt32: (score: Double, found: Int)] = [:]
        for word in asked {
            var counts: [UInt32: Int] = [:]
            for stem in word.stems {
                for posting in postings[Int(stem)] where chunks[Int(posting.chunk)] != nil { counts[posting.chunk, default: 0] += Int(posting.count) }
            }
            let rarity = log(1 + (Double(living) - Double(counts.count) + 0.5) / (Double(counts.count) + 0.5))
            for (chunk, count) in counts {
                let share = Double(chunks[Int(chunk)]?.length ?? 0) / usual, count = Double(count)
                let score = rarity * count * (Self.steepness + 1) / (count + Self.steepness * (1 - Self.evenness + Self.evenness * share))
                let old = scores[chunk] ?? (0, 0)
                scores[chunk] = (old.score + score, old.found + 1)
            }
        }

        var weights: [Int32: Double] = [:]
        let found = scores.compactMap { at, value -> (at: UInt32, file: Int32, score: Double, found: Int)? in
            guard let kept = chunks[Int(at)], let file = files[Int(kept.file)] else { return nil }
            let weight = weights[kept.file] ?? Self.weight(file, now: now)
            weights[kept.file] = weight
            return (at, kept.file, value.score * weight, value.found)
        }.sorted { ($0.score, $1.at) > ($1.score, $0.at) }
        var taken: [Int32: Int] = [:], hits: [NoteHit] = []
        for file in named {
            guard let place = places[file.path] else { continue }
            // The best of it, and what stands at its beginning when nothing in it is better.
            let pieces = place.chunks.map { (at: $0, value: scores[UInt32($0)] ?? (0, 0)) }.sorted { ($0.value.score, $1.at) > ($1.value.score, $0.at) }
            for piece in pieces.prefix(Self.mostOfNamed) where hits.count < limit {
                if let chunk = chunks[piece.at]?.chunk { hits.append(NoteHit(file: file, chunk: chunk, score: piece.value.score, found: piece.value.found)) }
            }
            taken[place.file] = Self.mostOfFile
        }
        let isNamed = !hits.isEmpty
        for one in found where taken[one.file, default: 0] < Self.mostOfFile {
            guard hits.count < limit, let chunk = chunks[Int(one.at)]?.chunk, let file = files[Int(one.file)] else { break }
            taken[one.file, default: 0] += 1
            hits.append(NoteHit(file: file, chunk: chunk, score: one.score, found: one.found))
        }
        return NoteSearch(hits: hits, asked: asked.count, isNamed: isNamed)
    }

    private static func weight(_ file: NoteFile, now: Date) -> Double {
        let days = max(now.timeIntervalSince(file.day) / 86_400, 0)
        return (1 + 0.5 * exp(-days / 30)) * (file.isMain ? 1.15 : 1) * (file.isAtTop ? 1.3 : 1)
    }

    /// Whether any note has it.
    private func isLiving(_ stem: Int32) -> Bool { postings[Int(stem)].contains { chunks[Int($0.chunk)] != nil } }

    /// The word itself and those that begin with it.
    private func alike(_ word: String) -> [Int32] {
        word.count < Self.longestBeginning ? stems[word].map { [$0] } ?? [] : beginning(with: word)
    }

    private func beginning(with word: String) -> [Int32] {
        var low = 0, high = alphabet.count
        while low < high {
            let middle = (low + high) / 2
            if alphabet[middle] < word { low = middle + 1 } else { high = middle }
        }
        return alphabet[low...].prefix(Self.mostAlike).prefix { $0.hasPrefix(word) }.compactMap { stems[$0] }
    }

    /// The notes at the top of the folders with their headings: registers and plans lie there. Every folder gets its share, its
    /// latest files first.
    public func topNotes(longest: Int) -> String {
        var roots: [String] = [], lines: [String: [String]] = [:]
        // A name in capital letters, TASKS.md or KANBAN.md, is mostly a register, and those must not be left out.
        func rank(_ file: NoteFile) -> Int { (file.isMain ? 2 : 0) + (file.name.prefix { $0 != "." }.contains(where: \.isLowercase) ? 0 : 1) }
        for file in allFiles.filter(\.isAtTop).sorted(by: { (rank($0), $0.modified, $1.path) > (rank($1), $1.modified, $0.path) }) {
            if lines[file.root] == nil { roots.append(file.root) }
            lines[file.root, default: []].append(file.shownPath + (file.title.isEmpty ? "" : ": \(file.title.prefix(80))") + "\n")
        }
        var taken: [String: String] = [:], length = 0
        for rank in 0..<(lines.values.map(\.count).max() ?? 0) {
            for root in roots {
                guard let line = lines[root].flatMap({ rank < $0.count ? $0[rank] : nil }), length + line.count <= longest else { continue }
                taken[root, default: ""] += line
                length += line.count
            }
        }
        return roots.compactMap { taken[$0] }.joined()
    }

    /// What there is to look in, for the one who asks: path and heading, the main folder and the latest first.
    public func listing(longest: Int = 6000) -> String {
        var text = "", length = 0
        for file in allFiles.sorted(by: { ($0.isMain ? 1 : 0, $0.day) > ($1.isMain ? 1 : 0, $1.day) }) {
            let line = file.shownPath + (file.title.isEmpty ? "" : ": \(file.title.prefix(80))") + "\n"
            if length + line.count > longest { break }
            text += line
            length += line.count
        }
        return text
    }
}
