import Compression
import Foundation

/// Unpacks a file of gzip piece by piece. The sum of what comes out is for the caller to compare.
public enum Gunzip {
    public enum Problem: Error { case damaged }

    private static let name: UInt8 = 8, piece = 1 << 20

    /// Not more than `most` bytes, whatever the file says.
    public static func unpack(_ packed: URL, to target: URL, most: Int64, isCancelled: () -> Bool = { false }) throws {
        let source = try FileHandle(forReadingFrom: packed)
        defer { try? source.close() }
        try skipHeader(source)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: target)
        defer { try? file.close() }
        // Between the header and the last eight bytes it is what Apple calls zlib.
        let filter = try InputFilter<Data>(.decompress, using: .zlib) { try source.read(upToCount: min($0, piece)) }
        var length: Int64 = 0
        while let data = try filter.readData(ofLength: piece), !data.isEmpty {
            if isCancelled() { throw CancellationError() }
            length += Int64(data.count)
            if length > most { throw Problem.damaged }
            try file.write(contentsOf: data)
        }
    }

    private static func skipHeader(_ source: FileHandle) throws {
        guard let header = try source.read(upToCount: 10), header.count == 10, header.starts(with: [0x1f, 0x8b, 8]) else { throw Problem.damaged }
        // Of what may follow only the name of the file is usual.
        switch header[3] {
        case 0: return
        case name:
            while let byte = try source.read(upToCount: 1)?.first { if byte == 0 { return } }
            throw Problem.damaged
        default: throw Problem.damaged
        }
    }
}
