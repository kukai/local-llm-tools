import NaturalLanguage
import SwiftUI
import Translation

/// 翻訳。iOS の Translation フレームワークで、端末の中で訳す。
/// 言語は自動で判定し、日本語なら英語に、それ以外なら日本語に訳す。
/// 訳すのは画面の translationTask（TextTabView）で、ここは何をどちらへ訳すかを決めて、結果を持つ。
@MainActor
final class TranslateModel: ObservableObject {
    @Published private(set) var output = ""
    @Published private(set) var status = ""
    @Published private(set) var working = false
    /// 「日本語 → 英語」など
    @Published private(set) var direction = ""
    /// 変わると、画面の translationTask が新しいセッションで訳す
    @Published private(set) var configuration: TranslationSession.Configuration?

    private var requested = ""
    /// 頼むたび、消すたびに増える番号。前の頼みの結果やエラーを、新しい頼みに混ぜないようにする
    private var request = 0

    private static let japanese = Locale.Language(identifier: "ja")
    private static let english = Locale.Language(identifier: "en")

    /// 訳を出すところを見せるか（訳した、訳している、訳せなかったのどれか）
    var active: Bool { working || !output.isEmpty || !status.isEmpty }

    /// 文章を訳す。
    func translate(_ text: String) {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        requested = source
        request += 1
        let detected = NLLanguageRecognizer.dominantLanguage(for: source)
        let from: Locale.Language?
        let to: Locale.Language
        if detected == .japanese {
            from = Self.japanese
            to = Self.english
        } else {
            // 判定できた言語はそのまま渡し、できなければ Translation に任せる
            from = detected.map { Locale.Language(identifier: $0.rawValue) }
            to = Self.japanese
        }
        direction = "\(Self.name(of: from)) → \(Self.name(of: to))"
        output = ""
        status = "訳しています…"
        working = true
        let next = TranslationSession.Configuration(source: from, target: to)
        if configuration == next {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }

    /// 訳を消す。訳している途中なら、その結果は使わない。
    func clear() {
        requested = ""
        request += 1
        working = false
        output = ""
        direction = ""
        status = ""
    }

    /// 画面の translationTask から呼ばれる。
    func run(_ session: TranslationSession) async {
        guard working, !requested.isEmpty else { return }
        let mine = request
        defer { if mine == request { working = false } }
        do {
            let response = try await session.translate(requested)
            // 訳している間に、消されたり別の文章に替わったりしていれば捨てる
            guard mine == request else { return }
            output = response.targetText
            status = ""
        } catch {
            guard mine == request else { return }
            status = "訳せませんでした: \(error.localizedDescription)"
        }
    }

    private static func name(of language: Locale.Language?) -> String {
        guard let code = language?.languageCode?.identifier else { return "自動" }
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
