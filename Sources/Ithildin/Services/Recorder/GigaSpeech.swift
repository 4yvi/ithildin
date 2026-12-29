/// GigaAM. Only its place: this version does not have it yet.
struct GigaSpeech: SpeechEngine {
    var isAvailable: Bool { false }

    func transcribe(_ tracks: [SpeechTrack], language: String, progress: @escaping SpeechProgress) async throws -> Speech {
        throw SpeechProblem.notHere
    }
}
