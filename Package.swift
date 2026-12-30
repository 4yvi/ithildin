// swift-tools-version:6.2
import Foundation
import PackageDescription

// scripts/build-native.sh puts whisper.cpp, ONNX Runtime and TinyASR there. Without them everything else still builds and the app
// says that it cannot transcribe.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
func isBuilt(_ name: String) -> Bool { FileManager.default.fileExists(atPath: root + "/Vendor/\(name).xcframework") }
let hasWhisper = isBuilt("whisper")
let speech: [Target] = hasWhisper ? [.binaryTarget(name: "whisper", path: "Vendor/whisper.xcframework")] : []
let speechDependencies: [Target.Dependency] = hasWhisper ? ["whisper"] : []
// Hears questions beside GigaAM. The program works without it.
let quick: [Target] = isBuilt("tinyasr") ? [.binaryTarget(name: "tinyasr", path: "Vendor/tinyasr.xcframework")] : []
// GigaAM on ONNX Runtime, in a process of its own.
let helper: [Target] = isBuilt("onnxruntime") ? [
    .binaryTarget(name: "onnxruntime", path: "Vendor/onnxruntime.xcframework"),
    // Only the headers are used: the program loads the library itself, after it has shut the network.
    .executableTarget(
        name: "ithildin-speech", dependencies: ["SpeechCore", "onnxruntime"] + quick.map { .target(name: $0.name) }, path: "Sources/IthildinSpeech",
        linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip_dylibs"])]
    )
] + quick : []

let package = Package(
    name: "Ithildin",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Ithildin", targets: ["Ithildin"]),
        .executable(name: "ithildin-hook", targets: ["ithildin-hook"])
    ],
    targets: [
        // Shared value types: colours, languages, motion, the home folder. No UI.
        .target(name: "IthildinKit"),
        // The light around the notch as a list of primitives. Pure, checked against the mock-up.
        .target(name: "LightCore", dependencies: ["IthildinKit"]),
        // Pixel icons, marks and flags.
        .target(name: "PixelCore", dependencies: ["IthildinKit"]),
        // Short sounds, counted from notes: no files. And what the owner has chosen of them.
        .target(name: "SoundCore"),
        // Live hints: what was asked, where the answer is, and the cards. No UI, no processes.
        .target(name: "HintCore", dependencies: ["IthildinKit"]),
        // What the notch shows and when: settings, states, their order, opening and closing, texts.
        .target(name: "NotchCore", dependencies: ["IthildinKit", "LightCore", "PixelCore", "SoundCore", "HintCore"]),
        // A day of meetings: who overlaps whom, links, and the numbers of every way to draw it.
        .target(name: "CalendarCore", dependencies: ["IthildinKit"]),
        .target(name: "ClaudeCore", dependencies: ["IthildinKit"]),
        .target(name: "RecorderCore", dependencies: ["IthildinKit"]),
        // What the speech helper tells the app, and its work as far as it needs no ONNX Runtime.
        .target(name: "SpeechCore"),
        .target(name: "SyncCore", dependencies: ["IthildinKit"]),
        .target(name: "CountryCore", dependencies: ["IthildinKit"]),
        // The small helper Claude Code runs on every hook. No Foundation: it has to start and leave in a moment.
        .executableTarget(name: "ithildin-hook", path: "Sources/IthildinHook"),
        .executableTarget(name: "Ithildin", dependencies: [
            "IthildinKit", "LightCore", "PixelCore", "SoundCore", "NotchCore",
            "CalendarCore", "ClaudeCore", "RecorderCore", "SpeechCore", "SyncCore", "CountryCore", "HintCore"
        ] + speechDependencies),
        .testTarget(name: "IthildinKitTests", dependencies: ["IthildinKit"]),
        .testTarget(name: "LightCoreTests", dependencies: ["LightCore"]),
        .testTarget(name: "PixelCoreTests", dependencies: ["PixelCore"]),
        .testTarget(name: "SoundCoreTests", dependencies: ["SoundCore"]),
        .testTarget(name: "HintCoreTests", dependencies: ["HintCore"]),
        .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore"]),
        .testTarget(name: "CalendarCoreTests", dependencies: ["CalendarCore"]),
        .testTarget(name: "ClaudeCoreTests", dependencies: ["ClaudeCore"]),
        .testTarget(name: "RecorderCoreTests", dependencies: ["RecorderCore"]),
        .testTarget(name: "SpeechCoreTests", dependencies: ["SpeechCore"]),
        .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
        .testTarget(name: "CountryCoreTests", dependencies: ["CountryCore"]),
        .testTarget(name: "IthildinTests", dependencies: ["Ithildin"]),
        // The services with their sockets and helpers. In a process of their own: the tests of the windows keep the main
        // thread busy for longer than a hook waits.
        .testTarget(name: "ServiceTests", dependencies: ["Ithildin", "ithildin-hook"])
    ] + speech + helper
)
