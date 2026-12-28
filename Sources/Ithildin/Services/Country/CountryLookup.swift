import CountryCore
import Foundation
import IthildinKit

/// Asks two services: one for the address the connection comes from, all the time, and one for the country of an address,
/// when it is a new one. Nothing is sent but the question.
struct CountryLookup: Sendable {
    var usesNetwork = true
    /// Nil when only `country` can be asked. The answer is nil when there is none.
    var address: (@Sendable () async -> String?)?
    /// The country of an address, or without one the address and the country of whoever asks.
    var country: @Sendable (_ ip: String?) async -> ServiceAnswer
    /// The network is another one or the questions are over: no connection is used again.
    var reset: @Sendable () -> Void = {}

    /// HTTPS and without a limit, so it can be asked every second. It answers with the address and nothing else.
    static let addressService = "https://api.ipify.org"

    /// Plain HTTP, because the free service has nothing else, and the ones with HTTPS allow far fewer questions. `Info.plist`
    /// allows it for this service only, and `ResponseParser` believes nothing. 45 questions a minute for one address, which
    /// behind a VPN is shared with strangers.
    static func countryService(_ ip: String?) -> String { "http://ip-api.com/json/\(ip ?? "")?fields=status,countryCode,query" }

    /// The question says neither the languages of the owner nor the version of the system, as the usual one would.
    static func request(_ address: String) -> URLRequest? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 3)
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
        configuration.timeoutIntervalForResource = 4
        return configuration
    }

    static func live() -> CountryLookup {
        let connections = Connections()
        return CountryLookup(
            address: {
                guard let (data, response) = await connections.get(addressService) else { return nil }
                return ResponseParser.address(data: data, statusCode: response.statusCode)
            },
            country: { ip in
                guard let (data, response) = await connections.get(countryService(ip)) else { return ServiceAnswer() }
                return ResponseParser.answer(
                    data: data, statusCode: response.statusCode, about: ip,
                    left: response.value(forHTTPHeaderField: "X-Rl"), reset: response.value(forHTTPHeaderField: "X-Ttl")
                )
            },
            reset: { connections.drop() }
        )
    }

    /// With a home of its own the app asks nobody. An answer may be written into `country.json`, the way the service would
    /// give it. Without the file there is no network.
    static func current(home: HomeFolder) -> CountryLookup {
        guard home.isOverridden else { return live() }
        let file = home.url.appendingPathComponent("country.json")
        return CountryLookup(usesNetwork: false, country: { _ in
            ServiceAnswer(lookup: try? ResponseParser.parse(data: Data(contentsOf: file), statusCode: 200))
        })
    }
}

/// Keeps a connection for a few seconds. A handshake every second would cost hundreds of megabytes a day, but an old
/// connection may still go the old way and tell the old address.
final class Connections: @unchecked Sendable {
    static let longest = 10.0

    private let lock = NSLock()
    private var session: URLSession?
    private var madeAt = Date.distantPast

    /// Nil when there is no answer.
    func get(_ address: String) async -> (Data, HTTPURLResponse)? {
        guard let request = CountryLookup.request(address) else { return nil }
        let session = current(now: Date())
        do {
            let (data, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse).map { (data, $0) }
        } catch {
            drop(session)
            return nil
        }
    }

    func current(now: Date) -> URLSession {
        lock.withLock {
            // A clock that was put back makes a new one too.
            if let session, (0..<Self.longest).contains(now.timeIntervalSince(madeAt)) { return session }
            session?.finishTasksAndInvalidate()
            let new = URLSession(configuration: CountryLookup.configuration(), delegate: NoRedirects(), delegateQueue: nil)
            (session, madeAt) = (new, now)
            return new
        }
    }

    /// Only the given one, if there is one: another may have taken its place.
    func drop(_ old: URLSession? = nil) {
        lock.withLock {
            if let old, old !== session { return }
            session?.finishTasksAndInvalidate()
            session = nil
        }
    }

    deinit { session?.finishTasksAndInvalidate() }

    /// The page of a hotel that wants a password is not an answer.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
