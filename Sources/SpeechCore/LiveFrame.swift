import Foundation

/// What the app hands to the helper while it listens: `u8 kind | u8 stream | u16 0 | u32 count | f64 start`, little-endian, and
/// then `count` samples as `Float32`, 16 kHz, mono.
public struct LiveFrame: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case audio = 1
        /// Whatever has been said until now is a whole phrase.
        case flush = 2
        /// Whatever has been said until now is forgotten.
        case reset = 3
    }

    public enum Problem: Error { case damaged }

    public static let sampleRate = 16_000, streams = 2, mostSamples = 16_000
    static let headerSize = 16

    public var kind: Kind
    public var stream: Int
    /// Of the first sample, in seconds of the clock of the app.
    public var start: Double
    public var samples: [Float]

    public init(_ kind: Kind, stream: Int, start: Double, samples: [Float] = []) {
        (self.kind, self.stream, self.start, self.samples) = (kind, stream, start, samples)
    }

    public var seconds: Double { Double(samples.count) / Double(Self.sampleRate) }

    public var data: Data {
        var data = Data(capacity: Self.headerSize + samples.count * 4)
        data.append(contentsOf: [kind.rawValue, UInt8(stream), 0, 0])
        withUnsafeBytes(of: UInt32(samples.count).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: start.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// Asks `read` for exactly so many bytes, again and again. Nil when it has no more.
    public init?(_ read: (Int) throws -> [UInt8]?) throws {
        guard let header = try read(Self.headerSize) else { return nil }
        let (count, bits) = header.withUnsafeBytes {
            (Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))),
             UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)))
        }
        start = Double(bitPattern: bits)
        guard let kind = Kind(rawValue: header[0]), Int(header[1]) < Self.streams, count <= Self.mostSamples, start.isFinite
        else { throw Problem.damaged }
        (self.kind, stream) = (kind, Int(header[1]))
        guard let body = try count == 0 ? [] : read(count * 4) else { return nil }
        samples = body.withUnsafeBytes { bytes in (0..<count).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } }
    }
}

/// The frames that wait for the model. When it cannot keep up, old sound is given up: a hint that comes late is no hint.
public struct LiveQueue: Sendable {
    /// Seconds of one stream that may wait, and what is kept when it is more.
    static let mostWaiting = 15.0, kept = 5.0

    private var frames = [[LiveFrame]](repeating: [], count: LiveFrame.streams)
    private var seconds = [Double](repeating: 0, count: LiveFrame.streams)
    private var dropped = [Double](repeating: 0, count: LiveFrame.streams)

    public init() {}

    public mutating func add(_ frame: LiveFrame) {
        let stream = frame.stream
        frames[stream].append(frame)
        seconds[stream] += frame.seconds
        guard seconds[stream] > Self.mostWaiting else { return }
        var left = seconds[stream]
        frames[stream].removeAll { old in
            // A word of the app is never lost.
            guard old.kind == .audio, left > Self.kept else { return false }
            left -= old.seconds
            return true
        }
        dropped[stream] += seconds[stream] - left
        seconds[stream] = left
    }

    /// The oldest sound goes first, so neither side waits for the other. A word of the app only waits for the sound that has
    /// come before it on its own side.
    public mutating func next() -> LiveFrame? {
        let waiting = frames.indices.filter { !frames[$0].isEmpty }
        guard let stream = waiting.first(where: { frames[$0][0].kind != .audio })
                ?? waiting.min(by: { frames[$0][0].start < frames[$1][0].start }) else { return nil }
        let frame = frames[stream].removeFirst()
        seconds[stream] -= frame.seconds
        return frame
    }

    /// Whether all sound of this side up to there has been handed out, and how much still waits.
    public func hasReached(_ time: Double, stream: Int) -> Bool { frames[stream].first { $0.kind == .audio }.map { $0.start >= time - 0.005 } ?? true }
    public func waiting(stream: Int) -> Double { seconds[stream] }

    /// Seconds that have been given up since the last question.
    public mutating func takeDropped() -> [(stream: Int, seconds: Double)] {
        defer { dropped = dropped.map { _ in 0 } }
        return dropped.enumerated().filter { $0.element > 0 }.map { ($0.offset, $0.element) }
    }
}
