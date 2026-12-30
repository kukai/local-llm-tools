// swift-tools-version: 6.0
// speak の Core ML 版読み上げサーバー。Irodori-TTS v5-Small-MF の Core ML 移植
// （Corvelis/irodori-tts-coreml、コミュニティ版）を使う。
import PackageDescription

let package = Package(
    name: "irodori-coreml-server",
    platforms: [.macOS(.v15)],
    dependencies: [
        // v0.3.1 の次のコミット（「です」の発音の修正）に固定する
        .package(url: "https://github.com/Corvelis/irodori-tts-coreml.git",
                 revision: "9da5f80878d289fc3539f13ea0bc9922ff257b1b"),
    ],
    targets: [
        .executableTarget(
            name: "irodori-coreml-server",
            dependencies: [.product(name: "IrodoriTTSV5", package: "irodori-tts-coreml")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
