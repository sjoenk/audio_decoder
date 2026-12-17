// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "audio_decoder",
    platforms: [
        .iOS("13.0"),
        .macOS("10.15")
    ],
    products: [
        .library(name: "audio-decoder", targets: ["audio_decoder"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "audio_decoder",
            dependencies: ["audio_decoder_native"],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        ),
        // MP3 decoding (dr_mp3) and PCM conversion in C, shared in spirit
        // with the Android plugin's android/src/main/cpp.
        .target(
            name: "audio_decoder_native",
            dependencies: []
        )
    ]
)
