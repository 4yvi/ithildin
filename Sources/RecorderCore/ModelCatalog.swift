import Foundation

/// A model file the app downloads on first use.
public struct ModelSpec: Equatable, Sendable {
    public let id: String
    public let fileName: String
    public let url: URL
    public let bytes: Int64
    /// Of the whole file. What does not match is not used.
    public let sha256: String
    /// When it comes packed with gzip: what comes. The others describe what lies on the disk.
    public let packed: Packed?

    public struct Packed: Equatable, Sendable {
        public let bytes: Int64, sha256: String

        public init(bytes: Int64, sha256: String) { (self.bytes, self.sha256) = (bytes, sha256) }
    }

    public init(id: String, fileName: String, url: URL, bytes: Int64, sha256: String, packed: Packed? = nil) {
        self.packed = packed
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

    // GigaAM v4 with punctuation, in low precision. The names on the disk say whose the files are: they share a folder.
    public static let gigaID = "gigaam-v4-e2e-rnnt-int8"
    public static let gigaEncoder = part(
        "v4_rnnt_encoder.int8.onnx", as: "gigaam-v4-encoder.int8.onnx",
        249_687_548, "2709bd3955d33d3f966e2ede092f957bf629010f48fbc120e3773343d8c7f922")
    public static let gigaDecoder = part(
        "v4_rnnt_e2e_decoder.int8.onnx", as: "gigaam-v4-e2e-decoder.int8.onnx",
        2_156_695, "8a2c5bda3f593e74edca88a63fc1fc29925a78f37ca31ec4a1183ba6449d6612")
    public static let gigaJoint = part(
        "v4_rnnt_e2e_joint.int8.onnx", as: "gigaam-v4-e2e-joint.int8.onnx",
        704_031, "b8a9206d22d64530a1ec8171f5a346da40da12f7af5d3a02d49c6fd0e4b19d03")
    public static let gigaVocabulary = part(
        "v4_rnnt_e2e_vocab.txt", as: "gigaam-v4-e2e-vocab.txt",
        9_982, "4af4f59269ff664ea6a55838b12fa0cb5e07bd5e019202b4d38b3fbc9275e923")
    /// Finds speech for GigaAM. Whisper has one in a format of its own.
    public static let gigaVAD = ModelSpec(
        id: "silero-vad-onnx",
        fileName: "gigaam-v4-silero-vad.onnx",
        url: URL(string: "https://huggingface.co/istupakov/silero-vad-onnx/resolve/4eb445749f1adca3812a6a971e870c7d344d733d/silero_vad.onnx")!,
        bytes: 2_204_103, sha256: "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")

    /// All of them are needed.
    public static let giga = [gigaEncoder, gigaDecoder, gigaJoint, gigaVocabulary, gigaVAD]

    /// TinyASR for English, Russian and Ukrainian: hears questions for the hints beside GigaAM. Nothing needs it.
    public static let quickEar = ModelSpec(
        id: "tinyasr-en-ru-uk",
        fileName: "tinyasr-en-ru-uk.tzf",
        url: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/en-ru-uk.tzf.gz")!,
        bytes: 38_257_705, sha256: "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69",
        packed: .init(bytes: 33_400_935, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"))

    private static func part(_ name: String, as fileName: String, _ bytes: Int64, _ sha256: String) -> ModelSpec {
        let folder = "https://huggingface.co/istupakov/gigaam-v4-onnx/resolve/8dc5855a691fb7f77081a46bf74c33980647c137/"
        return ModelSpec(id: fileName, fileName: fileName, url: URL(string: folder + name)!, bytes: bytes, sha256: sha256)
    }

    /// The author keeps the files at the first address and hands them out from the others.
    public static func mayLoad(from url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return ["huggingface.co", "hf.co"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
