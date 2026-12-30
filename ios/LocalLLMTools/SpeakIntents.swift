import AppIntents
import UIKit

/// 渡した文章を、アプリで選んだ声で読み上げる。
/// - chibi: アプリを開かずに読む。裏で音を鳴らし始められるのは AudioPlaybackIntent なので、SpeakChibiIntent に渡す
/// - Irodori: GPU を使い、裏では OS に断られるので、アプリを前面に出してから読む（前面に出る前に、システムが確認を出すことがある）
///
/// これ自体は AudioPlaybackIntent にしない。すると Irodori のときに、アプリが開かず、返したひとことも出なかった。
/// 作ってあるショートカットは型の名前でつながっているので、名前は変えない。
struct SpeakInBackgroundIntent: AppIntent {
    static let title: LocalizedStringResource = "テキストを読み上げる"
    static let description = IntentDescription("渡したテキストを、アプリで選んだ声で読み上げます。chibi ならアプリを開かずに、Irodori ならアプリを開いて読みます。")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "テキスト", description: "読み上げる文章")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$text) を読み上げる")
    }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SpeakError("読み上げる文章がありません")
        }
        let speaker = Shared.speaker
        guard speaker.engine == .irodori else {
            return .result(opensIntent: SpeakChibiIntent(text: text))
        }
        // 読めないと分かっているのに、アプリを開かない
        if let reason = speaker.unavailableReason { throw SpeakError(reason) }
        if UIApplication.shared.applicationState != .active {
            guard systemContext.currentMode.canContinueInForeground else {
                throw SpeakError("Irodori で読み上げるにはアプリを開く必要がありますが、今は開けませんでした")
            }
            try await continueInForeground(alwaysConfirm: false)
        }
        _ = try await startSpeaking { text }
        // 返す型をそろえるためのもの。文章が空なら何もしない
        return .result(opensIntent: SpeakChibiIntent(text: ""))
    }
}

/// アプリを開かずに chibi で読み上げる。SpeakInBackgroundIntent から続けて動かすためのもので、一覧には出さない。
/// WebView（WebKit の別プロセス）で動くので、裏で止められることもある。止められたら、アプリを開くと続きを読む。
struct SpeakChibiIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "chibi で読み上げる"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background

    @Parameter(title: "テキスト")
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if !text.isEmpty { try await startSpeakingInBackground(text) }
        return .result()
    }
}

/// クリップボードは、アプリが前面にないと読めない。そのため、選んだ声によらず、アプリを前面に出してから読み上げる。
struct SpeakClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "クリップボードを読み上げる"
    static let description = IntentDescription("クリップボードの文章を、アプリで選んだ声で読み上げます。アクションボタンに向いています。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // クリップボードは、アプリが前面にないと読めない（空に見える）。前面になってから読む
        let message: String
        do {
            message = try await startSpeaking { UIPasteboard.general.string ?? "" }
        } catch {
            message = error.localizedDescription
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// 会話画面を開いて、すぐ聞き始める。会話の画面に出る内容で足りるので、ひとことは返さない（Siri の声がマイクに入らないように）。
struct StartConversationIntent: AppIntent {
    static let title: LocalizedStringResource = "会話を始める"
    static let description = IntentDescription("会話画面を開いて、すぐ聞き始めます。アクションボタンに向いています。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await Shared.state.startConversation()
        return .result()
    }
}

struct LocalLLMToolsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartConversationIntent(),
                    phrases: ["\(.applicationName)で会話を始めて", "\(.applicationName)と話す"],
                    shortTitle: "会話を始める", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: SpeakClipboardIntent(),
                    phrases: ["\(.applicationName)でクリップボードを読み上げて"],
                    shortTitle: "クリップボードを読み上げ", systemImageName: "speaker.wave.2")
        AppShortcut(intent: SpeakInBackgroundIntent(),
                    phrases: ["\(.applicationName)で読み上げて"],
                    shortTitle: "テキストを読み上げ", systemImageName: "text.bubble")
    }
}

/// アプリを前面に出したときの読み上げを始めて、結果のひとことを返す。読み上げ中や会話の途中なら止めて、新しい文章に替える。
/// 読む文章は文章のタブに入るので、そのタブを開いて見せる。
@MainActor
private func startSpeaking(_ text: () -> String) async throws -> String {
    // 待っている間に、会話が聞き取った分に答え始めないよう、先に会話を止める
    Shared.conversation.yieldToReading()
    await Shared.state.waitUntilActive()
    let trimmed = text().trimmingCharacters(in: .whitespacesAndNewlines)
    let chunks = groupChunks(splitSentences(trimmed))
    guard !chunks.isEmpty else { throw SpeakError("読み上げる文章がありません") }
    let speaker = Shared.speaker
    let token = try speaker.beginStream()
    Shared.state.beginShortcutReading(token: token, text: trimmed)
    Shared.state.showText()
    speaker.append(chunks, to: token)
    speaker.endStream(token)
    return "読み上げます"
}

/// アプリを開かずに読み上げを始める（chibi だけ）。開いているタブは変えず、会話のタブでは画面の上の帯に出す。
/// 声が出るか、だめだと分かるまで待ってから返る。
/// 先に返ると、音が鳴り始める前にアプリが止められることがある。
@MainActor
private func startSpeakingInBackground(_ text: String) async throws {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let chunks = groupChunks(splitSentences(trimmed))
    guard !chunks.isEmpty else { throw SpeakError("読み上げる文章がありません") }
    let speaker = Shared.speaker
    let token = try speaker.beginStream(inBackground: true)
    Shared.conversation.yieldToReading()
    Shared.state.beginShortcutReading(token: token, text: trimmed)
    speaker.append(chunks, to: token)
    speaker.endStream(token)
    // ショートカットの処理は 30 秒ほどで打ち切られるので、その前に返る
    for _ in 0..<200 where speaker.isReading(token) && speaker.phase == .loading {
        try? await Task.sleep(for: .milliseconds(100))
    }
    if speaker.isReading(token), speaker.phase == .loading {
        throw SpeakError("声を作れていません。アプリを開くと続きを読みます")
    }
    if speaker.failed { throw SpeakError(speaker.status.isEmpty ? "読み上げられる文がありませんでした" : speaker.status) }
}

/// ショートカットのエラーに、理由の文をそのまま出す。
extension SpeakError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}
