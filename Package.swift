// swift-tools-version:6.2
import Foundation
import PackageDescription

// scripts/build-native.sh puts whisper.cpp there. Without it everything else still builds and the app says that it cannot
// transcribe.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let hasWhisper = FileManager.default.fileExists(atPath: root + "/Vendor/whisper.xcframework")
let speech: [Target] = hasWhisper ? [.binaryTarget(name: "whisper", path: "Vendor/whisper.xcframework")] : []
let speechDependencies: [Target.Dependency] = hasWhisper ? ["whisper"] : []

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
        // What the notch shows and when: settings, states, their order, opening and closing, texts.
        .target(name: "NotchCore", dependencies: ["IthildinKit", "LightCore", "PixelCore", "SoundCore"]),
        // A day of meetings: who overlaps whom, links, and the numbers of every way to draw it.
        .target(name: "CalendarCore", dependencies: ["IthildinKit"]),
        .target(name: "ClaudeCore", dependencies: ["IthildinKit"]),
        .target(name: "RecorderCore", dependencies: ["IthildinKit"]),
        .target(name: "SyncCore", dependencies: ["IthildinKit"]),
        .target(name: "CountryCore", dependencies: ["IthildinKit"]),
        // The small helper Claude Code runs on every hook. No Foundation: it has to start and leave in a moment.
        .executableTarget(name: "ithildin-hook", path: "Sources/IthildinHook"),
        .executableTarget(name: "Ithildin", dependencies: [
            "IthildinKit", "LightCore", "PixelCore", "SoundCore", "NotchCore",
            "CalendarCore", "ClaudeCore", "RecorderCore", "SyncCore", "CountryCore"
        ] + speechDependencies),
        .testTarget(name: "IthildinKitTests", dependencies: ["IthildinKit"]),
        .testTarget(name: "LightCoreTests", dependencies: ["LightCore"]),
        .testTarget(name: "PixelCoreTests", dependencies: ["PixelCore"]),
        .testTarget(name: "SoundCoreTests", dependencies: ["SoundCore"]),
        .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore"]),
        .testTarget(name: "CalendarCoreTests", dependencies: ["CalendarCore"]),
        .testTarget(name: "ClaudeCoreTests", dependencies: ["ClaudeCore"]),
        .testTarget(name: "RecorderCoreTests", dependencies: ["RecorderCore"]),
        .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
        .testTarget(name: "CountryCoreTests", dependencies: ["CountryCore"]),
        .testTarget(name: "IthildinTests", dependencies: ["Ithildin"]),
        // The services with their sockets and helpers. In a process of their own: the tests of the windows keep the main
        // thread busy for longer than a hook waits.
        .testTarget(name: "ServiceTests", dependencies: ["Ithildin", "ithildin-hook"])
    ] + speech
)
