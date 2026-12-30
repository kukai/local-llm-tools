import SwiftUI
import UIKit

enum AppTab: Hashable { case conversation, text }

/// ショートカットから始めた読み上げ（読み上げの番号と文章）。
struct ShortcutReading: Equatable {
    let token: Int
    let text: String
}

/// タブをまたいで共有する状態。
@MainActor
final class AppState: ObservableObject {
    @Published var tab: AppTab = .conversation
    /// 文章のタブの文章。会話の答えと訳のほかは、どこから読み上げても、読む文章がここに入る
    @Published var text = ""
    /// 読み上げの設定を開いているか（どのタブからも同じ設定を開く）
    @Published var showingSettings = false
    /// ショートカットから始めた読み上げ。会話のタブでは、画面の上の帯に出す
    @Published var shortcutReading: ShortcutReading?

    /// 会話画面を開いて聞き始める（ショートカット用）。読み上げている途中なら、それを止めて聞く。
    func startConversation() async {
        showingSettings = false
        tab = .conversation
        guard await waitUntilActive(), Shared.conversation.activity != .listening else { return }
        Shared.conversation.listen()
    }

    /// アプリが前面になるまで待つ（最長 5 秒）。前面になったら true。
    /// アプリが裏で動いているとき（会話で聞いている間など）は、ショートカットの処理が前面になる前に始まることがある。
    /// その間は、クリップボードを読めず、マイクも使えない。
    @discardableResult
    func waitUntilActive() async -> Bool {
        for _ in 0..<50 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return UIApplication.shared.applicationState == .active
    }

    /// 文章を入れ替える。前の文章の訳と、前の文章に足している途中の文字起こしは残さない。
    func replaceText(_ text: String) {
        Shared.listener.release()
        Shared.translator.clear()
        self.text = text
    }

    /// 文章と訳を消す。
    func clearText() {
        replaceText("")
        Shared.listener.clearStatus()
    }

    /// 文章のタブで話す。会話で聞いている途中なら、会話を止めてから始める。
    func dictate() {
        Shared.conversation.yieldToDictation()
        Task {
            await Shared.listener.waitUntilFinished()
            Shared.listener.startMic()
        }
    }

    /// 音声ファイルを文章のタブの文章に足す。会話で聞いている途中なら、会話を止めてから始める。
    func transcribe(file url: URL) {
        Shared.conversation.yieldToDictation()
        Task {
            await Shared.listener.waitUntilFinished()
            Shared.listener.transcribe(file: url)
        }
    }

    /// 今の画面のまま読み上げる。読み始められたら、読む文章は文章のタブにも入る。
    func readAloud(_ text: String) {
        if Shared.speaker.speak(text) { replaceText(text) }
    }

    /// ショートカットの読み上げを始めた。読む文章は、文章のタブにも入る。
    func beginShortcutReading(token: Int, text: String) {
        replaceText(text)
        shortcutReading = ShortcutReading(token: token, text: text)
    }

    /// 文章のタブを見せる。
    func showText() {
        showingSettings = false
        tab = .text
    }

    /// 会話で聞く。
    func converse(_ text: String) {
        tab = .conversation
        Shared.conversation.send(text)
    }
}
