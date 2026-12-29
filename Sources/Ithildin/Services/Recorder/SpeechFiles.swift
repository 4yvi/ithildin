import Foundation
import IthildinKit
import NotchCore
import RecorderCore

/// The files of a speech model that are not here yet. Nil instead of it when there is nothing to tell.
enum SpeechFilesState: Equatable, Sendable {
    /// 0…100
    case downloading(Int)
    /// Nil: there is no connection.
    case failed(String?)

    var hasFailed: Bool { if case .failed = self { true } else { false } }

    func text(_ lang: Lang) -> String {
        switch self {
        case .downloading(let percent): Formatters(lang).downloading(percent)
        case .failed(let why): Formatters(lang).notDownloaded(why ?? Phrase.noConnection(lang))
        }
    }
}

/// Brings the files of the speech models, once however many wait for them, and knows how far that is.
@MainActor
final class SpeechFiles {
    /// Something in `state` is different, or a download has begun or ended.
    var onChange: () -> Void = {}
    /// They have been downloaded just now.
    var onArrival: (SpeechModel) -> Void = { _ in }

    private struct Load {
        let id: UUID, task: Task<Void, Never>
        /// Nil while it only looks what is here.
        var percent: Int?
        var waiting: [UUID: AsyncThrowingStream<Int, any Error>.Continuation] = [:]
    }

    private let engines: any TextEngines
    private var loads: [SpeechModel: Load] = [:]
    private var failures: [SpeechModel: SpeechFilesState] = [:]
    /// The one the owner has chosen. It is brought even when nobody waits for it.
    private var kept: SpeechModel?

    init(engines: any TextEngines) { self.engines = engines }

    func state(of model: SpeechModel) -> SpeechFilesState? { loads[model].flatMap(\.percent).map(SpeechFilesState.downloading) ?? failures[model] }

    var isDownloading: Bool { loads.values.contains { $0.percent != nil } }

    /// From now on this is the chosen one. A failure from before is forgotten.
    func keep(_ model: SpeechModel) {
        let old = kept
        kept = model
        if let old, old != model { dropUnwanted(old) }
        forgive(model)
        if engines.canTranscribe(with: model) { load(model) }
    }

    /// The next one who waits may try again. Otherwise all recordings that wait would try one after another.
    func forgive(_ model: SpeechModel) {
        if failures.removeValue(forKey: model) != nil { onChange() }
    }

    /// Returns when everything is here, or throws `SpeechProblem.notDownloaded`.
    func wait(for model: SpeechModel, progress: (Int) -> Void) async throws {
        if case .failed(let why) = failures[model] { throw SpeechProblem.notDownloaded(why) }
        load(model)
        let (percents, teller) = AsyncThrowingStream<Int, any Error>.makeStream(), id = UUID()
        loads[model]?.waiting[id] = teller
        if let percent = loads[model]?.percent { teller.yield(percent) }
        // Ends without an error when the task is cancelled.
        defer {
            loads[model]?.waiting[id] = nil
            dropUnwanted(model)
        }
        for try await percent in percents { progress(percent) }
        try Task.checkCancellation()
    }

    /// For the end of the app.
    func stop() {
        kept = nil
        for model in loads.keys { end(model, throwing: CancellationError()) }
    }

    private func load(_ model: SpeechModel) {
        if loads[model] != nil { return }
        let id = UUID()
        loads[model] = Load(id: id, task: Task { [weak self, engines] in
            do {
                try await engines.prepare(model) { percent in Task { @MainActor in self?.heard(model, id, percent) } }
                self?.ended(model, id, nil)
            } catch { self?.ended(model, id, error) }
        })
    }

    /// The report comes from another thread, sometimes after the work it is about.
    private func heard(_ model: SpeechModel, _ id: UUID, _ percent: Int) {
        guard let load = loads[model], load.id == id, percent > load.percent ?? -1 else { return }
        loads[model]?.percent = percent
        load.waiting.values.forEach { $0.yield(percent) }
        onChange()
    }

    private func ended(_ model: SpeechModel, _ id: UUID, _ error: (any Error)?) {
        guard let load = loads[model], load.id == id else { return }
        guard let error else {
            end(model, throwing: nil)
            if load.percent != nil { onArrival(model) }
            return
        }
        let why = Self.isOffline(error) ? nil : error.localizedDescription
        failures[model] = .failed(why)
        end(model, throwing: SpeechProblem.notDownloaded(why))
    }

    private func end(_ model: SpeechModel, throwing error: (any Error)?) {
        guard let load = loads.removeValue(forKey: model) else { return }
        load.task.cancel()
        load.waiting.values.forEach { $0.finish(throwing: error) }
        onChange()
    }

    private func dropUnwanted(_ model: SpeechModel) {
        if model != kept, let load = loads[model], load.waiting.isEmpty { end(model, throwing: nil) }
    }

    static func isOffline(_ error: any Error) -> Bool {
        let codes: [URLError.Code] = [
            .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
            .dataNotAllowed, .internationalRoamingOff
        ]
        return (error as? URLError).map { codes.contains($0.code) } ?? false
    }
}
