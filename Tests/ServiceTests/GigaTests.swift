import Foundation
import NotchCore
import RecorderCore
import SpeechCore
import Testing
@testable import Ithildin

/// GigaAM without its model: other programs stand in for the helper, and nothing is downloaded.
struct GigaTests {
    private final class Place {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ith-giga-\(UUID().uuidString.prefix(8))", isDirectory: true)
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }

        /// A program that says these reports and then does something else.
        func helper(_ reports: [SpeechReport], then end: String) throws -> SpeechHelper {
            let lines = try reports.reduce(Data()) { try $0 + $1.line }, said = url.appendingPathComponent("said"), program = url.appendingPathComponent("helper")
            try lines.write(to: said)
            try Data("#!/bin/sh\necho loading >&2\ncat '\(said.path)'\n\(end)\n".utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
            return SpeechHelper(program, arguments: [])
        }
    }

    private static let phrase = SpeechReport.phrase(track: 0, start: 1, end: 2, text: "The moon base is ready")

    @Test func onlyAWholeTextCounts() async throws {
        let place = try Place(), told = Shared<[Int]>([])
        let whole = try place.helper([Self.phrase, .progress(percent: 60), .done], then: "exit 0")
        #expect(try await whole.reports { percent in told.edit { $0.append(percent) } } == [Self.phrase, .done] && told.value == [60])
        // Cut off in the middle, and broken after the last line.
        for (reports, end) in [([Self.phrase], "echo 'no memory' >&2; exit 0"), ([Self.phrase, .done], "echo 'no memory' >&2; kill -9 $$")] {
            let broken = try place.helper(reports, then: end)
            let error = await #expect(throws: SpeechHelper.Problem.self) { try await broken.reports { _ in } }
            #expect(error?.errorDescription == "The transcript has failed: no memory")
        }
    }

    /// Also one that does not listen.
    @Test(arguments: ["exec sleep 60", "trap '' TERM; while true; do sleep 0.1; done"]) func aCancelledHelperIsGone(end: String) async throws {
        let place = try Place(), helper = try place.helper([.progress(percent: 1)], then: end), hasBegun = Shared(false)
        let task = Task { try await helper.reports { _ in hasBegun.value = true } }
        while !hasBegun.value { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(200))
        let pid = helper.processIdentifier, start = ContinuousClock.now
        #expect(kill(pid, 0) == 0)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(kill(pid, 0) != 0 && ContinuousClock.now - start < .seconds(3))
    }

    @Test func aPackedModelComesOutAsItWas() throws {
        let place = try Place(), packed = place.url.appendingPathComponent("a.gz"), whole = place.url.appendingPathComponent("a")
        // "moon base" forty times, packed by gzip with its name.
        try #require(Data(base64Encoded: "H4sICB5UNGsAA2EAy83Pz1NISixOzR1l0JIBAMn07DBoAQAA")).write(to: packed)
        try Gunzip.unpack(packed, to: whole, most: 360)
        #expect(try String(contentsOf: whole, encoding: .utf8) == String(repeating: "moon base", count: 40))
        #expect(throws: Gunzip.Problem.self) { try Gunzip.unpack(packed, to: whole, most: 359) }
        #expect(throws: Gunzip.Problem.self) { try Gunzip.unpack(whole, to: packed, most: 360) }
    }

    @Test func aSetIsThereWhenAllOfItIs() async throws {
        let place = try Place(), content = place.url.appendingPathComponent("content")
        let specs = try [1000, 3000, 6000].map { size in
            try Data(count: size).write(to: content)
            return ModelSpec(
                id: "\(size)", fileName: "part-\(size)", url: ModelCatalog.vad.url, bytes: Int64(size), sha256: try ModelLocator.sha256(of: content)
            )
        }
        let own = place.url.appendingPathComponent("models"), files = ModelFiles(models: ModelLocator(own: own, others: []), mayDownload: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: own.appendingPathComponent("part-1000"))
        let told = Shared<[Int]>([]), isOffline = Shared(true)
        func bring() async throws -> [String: URL] {
            try await files.urls(specs, { percent in told.edit { $0.append(percent) } }, download: { spec, folder, progress in
                [0, 50].forEach(progress)
                if spec.bytes == 6000 && isOffline.value { throw URLError(.notConnectedToInternet) }
                progress(100)
                let file = folder.appendingPathComponent(spec.fileName)
                try Data(count: Int(spec.bytes)).write(to: file)
                return file
            })
        }
        await #expect(throws: URLError.self) { _ = try await bring() }
        #expect(told.value == [10, 10, 25, 40, 40, 40, 70])
        #expect(try await files.present(specs) == nil)
        // What has come stays.
        isOffline.value = false
        told.value = []
        #expect(try await bring().count == 3 && told.value == [40, 40, 70, 100])
        #expect(try await files.present(specs)?["6000"]?.lastPathComponent == "part-6000")
        // Right in size, wrong inside.
        try Data(repeating: 1, count: 3000).write(to: own.appendingPathComponent("part-3000"))
        #expect(try await files.present(specs) == nil)
    }

    @Test func theLanguageIsHeardFromTheText() {
        func language(_ text: String) -> String? { GigaSpeech.language(of: [TranscriptSegment(start: 0, end: 1, text: text, speaker: .me)]) }
        #expect(language("Лунная база готова, можно лететь") == "ru" && language("The moon base is ready for us") == "en")
        #expect(GigaSpeech.language(of: []) == nil)
        #expect(Set(ModelCatalog.giga.map(\.fileName) + [ModelCatalog.whisper, ModelCatalog.vad, ModelCatalog.summarizer].map(\.fileName)).count == 8)
    }
}
