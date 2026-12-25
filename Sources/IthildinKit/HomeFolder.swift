import Foundation

/// Where the app keeps its files. `ITHILDIN_HOME` moves everything into another folder, so that a debug run
/// never touches the real data.
public struct HomeFolder: Equatable, Sendable {
    public let url: URL
    public let isOverridden: Bool

    public init(environment: [String: String], applicationSupport: URL) {
        if let path = environment["ITHILDIN_HOME"], !path.isEmpty {
            url = URL(fileURLWithPath: path, isDirectory: true)
            isOverridden = true
        } else {
            url = applicationSupport.appendingPathComponent("Ithildin", isDirectory: true)
            isOverridden = false
        }
    }
}
