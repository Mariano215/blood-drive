// swift-tools-version: 5.10
import PackageDescription

// Where an app keeps its frameworks. Sparkle is one.
let frameworks: [LinkerSetting] = [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]

let package = Package(
    name: "BloodVoice",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/soniqo/speech-swift", exact: "0.0.30"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .executableTarget(name: "BloodVoice", dependencies: [
            .product(name: "AudioCommon", package: "speech-swift"),
            .product(name: "SpeechVAD", package: "speech-swift"),
            .product(name: "ParakeetStreamingASR", package: "speech-swift"),
            .product(name: "KokoroTTS", package: "speech-swift"),
            .product(name: "PocketTTS", package: "speech-swift"),
            "Packaged", "Updating", "InnerFiles",
        ], resources: [.copy("Recordings")], linkerSettings: frameworks),
        // A program of its own, so drawing never slows the voice, and a crash there never stops it.
        .executableTarget(name: "Fang", resources: [.copy("Art")]),
        // The rest is for the one app that package.sh makes. In a source build it does nothing.
        .target(name: "Packaged"),
        .target(name: "Updating", dependencies: ["Packaged", .product(name: "Sparkle", package: "Sparkle")]),
        .target(name: "InnerFiles"),
        .executableTarget(name: "Launcher", dependencies: ["Packaged"]),
        .testTarget(name: "FangTests", dependencies: ["Fang"]),
        .testTarget(name: "BloodVoiceTests", dependencies: ["BloodVoice"]),
        .testTarget(name: "PackagedTests", dependencies: ["Packaged"]),
    ]
)

// The voice app of update_test.py, without a window. It is never in a normal build.
if Context.environment["BLOOD_DRIVE_STAND_IN"] != nil {
    package.targets.append(.executableTarget(name: "StandIn", dependencies: ["Packaged", "Updating"], path: "Tests/StandIn", linkerSettings: frameworks))
}
