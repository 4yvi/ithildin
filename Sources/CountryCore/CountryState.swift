import Foundation

/// The country the connection comes out of.
public enum CountryState: Equatable, Sendable {
    case unknown, offline
    case known(code: String, ip: String, previous: String?, changedAt: Date?)
}
