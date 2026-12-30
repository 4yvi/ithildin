import Foundation

/// The sound of the others on its way through one session of TinyASR: its times become those of the frames, and its events
/// question marks.
public struct QuickTrack: Sendable {
    /// Words that are final still tell whether something follows a mark.
    private static let mostKept = 60
    /// Seconds a word may still move back, whose time is asked for.
    private static let longest = 60.0

    private struct Event: Decodable {
        var type: String
        var words, open, tail: [QuickWord]?
        var p: Double?
    }

    private var watch = QuestionWatch()
    private var kept: [QuickWord] = [], open: [QuickWord] = []
    /// Which moment a sample belongs to, for this one and all that follow.
    private var anchors: [(sample: Int, time: Double)] = []
    private var length = 0

    public init() {}

    /// The end of all that has been heard.
    private var now: Double { time(of: length) }

    /// False when this sound does not go on where the last one has ended. Then a new session has to begin.
    public mutating func add(start: Double, count: Int) -> Bool {
        if anchors.isEmpty { anchors = [(0, start)] }
        let gap = start - now
        if gap > LiveTrack.longestGap || gap < -LiveTrack.longestWayBack { return false }
        // Buffers come a little early and late. It must not add up.
        if abs(gap) > 0.01 { anchors.append((length, start)) }
        while anchors.count > 1, anchors[1].sample < length - Int(Self.longest) * LiveFrame.sampleRate { anchors.removeFirst() }
        length += count
        return true
    }

    /// What the session has said to that sound: a JSON array of events, or nothing.
    public mutating func hear(_ json: Data) throws -> [QuickSignal] {
        var isOver = false
        for event in json.count > 2 ? try JSONDecoder().decode([Event].self, from: json) : [] {
            switch event.type {
            case "commit": (kept, open) = ((kept + placed(event.words)).suffix(Self.mostKept), [])
            case "partial": open = placed(event.open) + placed(event.tail)
            case "eou": isOver = isOver || (event.p ?? 0) > 0.5
            default: break
            }
        }
        return watch.hear(kept + open, isOver: isOver, now: now)
    }

    /// The session is over in the middle of it.
    public mutating func end() -> [QuickSignal] { watch.drop(now: now) }

    private func placed(_ words: [QuickWord]?) -> [QuickWord] {
        (words ?? []).map { word in
            func place(_ seconds: Double) -> Double { time(of: Int(seconds * Double(LiveFrame.sampleRate))) }
            let start = place(word.start)
            return QuickWord(word.text, start: start, end: max(start, place(word.end)))
        }
    }

    private func time(of sample: Int) -> Double {
        guard let anchor = anchors.last(where: { $0.sample <= sample }) ?? anchors.first else { return 0 }
        return anchor.time + Double(sample - anchor.sample) / Double(LiveFrame.sampleRate)
    }
}

/// The sound that waits for TinyASR. A signal that comes late is none, so it does not catch up: it begins anew.
public struct QuickQueue: Sendable {
    static let mostWaiting = 1.0

    private var frames: [LiveFrame] = [], seconds = 0.0, isBroken = false

    public init() {}

    public var isEmpty: Bool { frames.isEmpty }

    public mutating func add(_ frame: LiveFrame) {
        // Whatever the app says ends the sound before it.
        if frame.kind != .audio { return clear() }
        if seconds + frame.seconds > Self.mostWaiting { clear() }
        frames.append(frame)
        seconds += frame.seconds
    }

    /// `isBroken`: something is missing before them.
    public mutating func take() -> (frames: [LiveFrame], isBroken: Bool) {
        defer { (frames, seconds, isBroken) = ([], 0, false) }
        return (frames, isBroken)
    }

    private mutating func clear() { (frames, seconds, isBroken) = ([], 0, true) }
}
