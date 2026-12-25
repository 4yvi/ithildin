import CountryCore
import Foundation
import IthildinKit

/// Asks one service for the address the connection comes from. Nothing is sent but the question.
struct CountryLookup: Sendable {
    var usesNetwork = true
    var ask: @Sendable () async throws -> IPLookup

    /// Plain HTTP, because the free service has nothing else, and the ones with HTTPS allow far fewer questions a day than
    /// one in 30 seconds. `Info.plist` allows it for this address only, and `ResponseParser` believes nothing.
    static let address = "http://ip-api.com/json/?fields=status,countryCode,query"

    /// The question says neither the languages of the owner nor the version of the system, as the usual one would.
    static func request() -> URLRequest? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        request.setValue("Ithildin", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 15
        return configuration
    }

    static func live() -> CountryLookup {
        let session = URLSession(configuration: configuration(), delegate: NoRedirects(), delegateQueue: nil)
        return CountryLookup {
            guard let request = request() else { throw LookupError.malformedJSON }
            let (data, response) = try await session.data(for: request)
            return try ResponseParser.parse(data: data, statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }

    /// With a home of its own the app asks nobody. An answer may be written into `country.json`, the way the service would
    /// give it. Without the file there is no network.
    static func current(home: HomeFolder) -> CountryLookup {
        guard home.isOverridden else { return live() }
        let file = home.url.appendingPathComponent("country.json")
        return CountryLookup(usesNetwork: false) { try ResponseParser.parse(data: Data(contentsOf: file), statusCode: 200) }
    }

    /// The page of a hotel that wants a password is not an answer.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
