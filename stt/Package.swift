// swift-tools-version: 6.2
// listen の文字起こし。macOS 26 から入った Speech.framework の SpeechAnalyzer / SpeechTranscriber を
// 使う（端末の中で動き、モデルは macOS が管理する）。外部のライブラリには頼らない。
import PackageDescription

let package = Package(
    name: "listen-transcriber",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "listen-transcriber"),
    ]
)
