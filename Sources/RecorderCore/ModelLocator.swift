import Foundation

/// Finds the models on the disk. Those that Meeting Reporter has downloaded are used where they are.
public struct ModelLocator: Sendable {
    /// The folder new ones go to.
    public let own: URL
    private let others: [URL]

    public init(own: URL, others: [URL]) {
        self.own = own
        self.others = others
    }

    /// Nil when it has to be downloaded first.
    public func url(for spec: ModelSpec) -> URL? {
        ([own] + others).map { $0.appendingPathComponent(spec.fileName) }.first { url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)[.size] as? NSNumber)?.int64Value
            return size.map { ModelCatalog.looksComplete(actualBytes: $0, spec: spec) } ?? false
        }
    }
}
