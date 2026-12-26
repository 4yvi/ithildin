import Darwin
import Foundation

/// `llama-server` of llama.cpp, which runs only while a summary is being written. A program of its own, because it cannot
/// live in one binary with whisper.cpp. It listens to this Mac only, on a port the system has picked, and wants a key: a
/// conversation is nothing for the other programs.
final class LlamaServer: @unchecked Sendable {
    enum Problem: LocalizedError {
        case missing, notReady, stranger, badAnswer

        var errorDescription: String? {
            switch self {
            case .missing: "This build cannot write summaries"
            case .notReady, .stranger: "The language model does not start"
            case .badAnswer: "The language model gave no answer"
            }
        }
    }

    /// The shell becomes the server, so the server is our own child and its number is known. What stays of the shell waits
    /// for the end of the pipe from this app. That comes however the app ends, a crash too.
    static let script = """
    exec 3<&0
    ( cat <&3 >/dev/null; [ "$(ps -p $$ -o comm=)" = "$0" ] && kill -9 $$ ) >/dev/null 2>&1 &
    exec "$0" "$@" 3<&- </dev/null
    """

    private let process = Process(), lifeline = Pipe()
    private let port: UInt16, key = UUID().uuidString
    private let session: URLSession

    var processIdentifier: Int32 { process.processIdentifier }

    init(binary: URL, arguments: [String]) throws {
        port = try Self.freePort()
        let settings = URLSessionConfiguration.ephemeral
        // A long meeting takes its time.
        settings.timeoutIntervalForRequest = 900
        settings.timeoutIntervalForResource = 3600
        session = URLSession(configuration: settings)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.script, binary.path] + arguments + ["--host", "127.0.0.1", "--port", String(port)]
        process.environment = ["LLAMA_API_KEY": key, "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        process.standardInput = lifeline
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    convenience init(binary: URL, model: URL) throws {
        try self.init(binary: binary, arguments: [
            "-m", model.path, "-c", "16384", "-ngl", "99", "--parallel", "1", "--no-webui", "--no-slots"
        ])
    }

    deinit { end() }

    /// Another program may take the port between the moment the system has picked it and the start of the server. Then
    /// there is another try with another port.
    static func ready(
        tries: Int = 3, seconds: Double = 300, isolation: isolated (any Actor)? = #isolation, _ make: () throws -> LlamaServer
    ) async throws -> LlamaServer {
        for left in (0..<tries).reversed() {
            let server = try make()
            do {
                try await server.waitUntilReady(seconds: seconds)
                return server
            } catch {
                // One that still runs is slow, not in the way.
                let mayTryAgain = left > 0 && !Task.isCancelled && (error as? Problem == .stranger || !server.process.isRunning)
                server.end()
                if !mayTryAgain { throw error }
            }
        }
        throw Problem.notReady
    }

    /// Loading a model from a slow disk may take minutes.
    func waitUntilReady(seconds: Double = 300) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            guard process.isRunning else { throw Problem.notReady }
            let question = try request("health", timeout: 5)
            if let (_, answer) = try? await session.data(for: question), (answer as? HTTPURLResponse)?.statusCode == 200 {
                guard await isOurs() else { throw Problem.stranger }
                return
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw Problem.notReady
    }

    /// Only our server knows the key: it lets nobody in without it, and us with it. Nothing of a conversation is sent before.
    private func isOurs() async -> Bool {
        guard await code(key: UUID().uuidString) == 401, await code(key: key) == 200 else { return false }
        return process.isRunning
    }

    private func code(key: String) async -> Int? {
        guard var question = try? request("props", timeout: 10) else { return nil }
        question.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return ((try? await session.data(for: question))?.1 as? HTTPURLResponse)?.statusCode
    }

    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        struct Message: Codable { var role: String, content: String }
        struct Question: Encodable {
            var messages: [Message], temperature = 0.1, maxTokens: Int
            enum CodingKeys: String, CodingKey { case messages, temperature, maxTokens = "max_tokens" }
        }
        struct Choice: Decodable { var message: Message }
        struct Answer: Decodable { var choices: [Choice] }

        var request = try request("v1/chat/completions", timeout: 900)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let messages = [Message(role: "system", content: system), Message(role: "user", content: user)]
        request.httpBody = try JSONEncoder().encode(Question(messages: messages, maxTokens: maxTokens))
        guard process.isRunning else { throw Problem.badAnswer }
        let (data, answer) = try await session.data(for: request)
        guard process.isRunning, (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.badAnswer }
        let text = (try? JSONDecoder().decode(Answer.self, from: data))?.choices.first?.message.content
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw Problem.badAnswer }
        return text
    }

    /// Gone when this returns.
    func end() {
        session.invalidateAndCancel()
        if process.isRunning {
            process.terminate()
            let end = Date().addingTimeInterval(2)
            while process.isRunning && Date() < end { usleep(20_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        try? lifeline.fileHandleForWriting.close()
    }

    private func request(_ path: String, timeout: Double) throws -> URLRequest {
        guard let url = URL(string: "http://127.0.0.1:\(port)/\(path)") else { throw Problem.notReady }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func freePort() throws -> UInt16 {
        let file = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(file) }
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let isFound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, size) == 0 && getsockname(file, $0, &size) == 0 }
        }
        guard isFound else { throw Problem.notReady }
        return UInt16(bigEndian: address.sin_port)
    }
}
