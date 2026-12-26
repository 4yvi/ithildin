import Foundation

/// A model file the app downloads on first use.
public struct ModelSpec: Equatable, Sendable {
    public let id: String
    public let fileName: String
    public let url: URL
    public let bytes: Int64
    /// Of the whole file. What does not match is not used.
    public let sha256: String

    public init(id: String, fileName: String, url: URL, bytes: Int64, sha256: String) {
        self.id = id
        self.fileName = fileName
        self.url = url
        self.bytes = bytes
        self.sha256 = sha256
    }
}

/// The addresses name one version each: a newer file under the same name would not match its sum.
public enum ModelCatalog {
    public static let whisper = ModelSpec(
        id: "whisper-large-v3-turbo-q5_0",
        fileName: "ggml-large-v3-turbo-q5_0.bin",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin")!,
        bytes: 574_041_195, sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2")

    /// Voice activity detector: Whisper gets only speech, so it does not invent phrases on silence.
    public static let vad = ModelSpec(
        id: "silero-v5.1.2",
        fileName: "ggml-silero-v5.1.2.bin",
        url: URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin")!,
        bytes: 885_098, sha256: "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf")

    public static let summarizer = ModelSpec(
        id: "qwen3-4b-instruct-2507-q4_k_m",
        fileName: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
        url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
        bytes: 2_497_281_120, sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597")

    /// The author keeps the files at the first address and hands them out from the others.
    public static func mayLoad(from url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return ["huggingface.co", "hf.co"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
