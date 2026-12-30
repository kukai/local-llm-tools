// swift-tools-version: 6.0
// speak の chibi-tts 版。chibi-runtime（npm、WebAssembly）を macOS 標準の JavaScriptCore で動かす。
// 外部のライブラリにも、Node などの JavaScript の実行環境にも頼らない。
// ビルドしたら、JIT を使えるように allow-jit を付けて署名し直す（README の「chibi で読み上げる」）。
import PackageDescription

let package = Package(
    name: "chibi-speak",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "chibi-speak",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
