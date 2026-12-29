// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BloodVoice",
    platforms: [.macOS("15.0")],
    dependencies: [.package(url: "https://github.com/soniqo/speech-swift", exact: "0.0.30")],
    targets: [
        .executableTarget(name: "BloodVoice", dependencies: [
            .product(name: "AudioCommon", package: "speech-swift"),
            .product(name: "SpeechVAD", package: "speech-swift"),
            .product(name: "ParakeetStreamingASR", package: "speech-swift"),
            .product(name: "KokoroTTS", package: "speech-swift"),
            .product(name: "PocketTTS", package: "speech-swift"),
        ], resources: [.copy("Recordings")]),
        // A program of its own, so drawing never slows the voice, and a crash there never stops it.
        .executableTarget(name: "Fang", resources: [.copy("Art")]),
        .testTarget(name: "FangTests", dependencies: ["Fang"]),
        .testTarget(name: "BloodVoiceTests", dependencies: ["BloodVoice"]),
    ]
)
