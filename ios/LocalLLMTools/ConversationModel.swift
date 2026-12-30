import FoundationModels
import SwiftUI

/// 会話。話しかける（または文字で聞く）→ Foundation Models（端末の中の LLM）が答える → 答えを読み上げる、を 1 か所で回す。
/// 「続けて話す」がオンなら、読み上げが終わったらまた聞き始める。
@MainActor
final class ConversationModel: ObservableObject {
    struct Message: Identifiable, Equatable {
        enum Role { case user, assistant }
        let id = UUID()
        let role: Role
        var text: String
    }

    enum Activity: Equatable {
        case idle
        case listening
        case thinking
        case speaking
    }

    @Published private(set) var messages: [Message] = []
    @Published var draft = ""
    @Published private(set) var activity: Activity = .idle
    @Published private(set) var status = ""
    /// 答えを読み上げる
    @Published var speakAnswers: Bool {
        didSet { UserDefaults.standard.set(speakAnswers, forKey: Self.speakKey) }
    }
    /// 読み上げが終わったら、また聞き始める
    @Published var handsFree: Bool {
        didSet { UserDefaults.standard.set(handsFree, forKey: Self.handsFreeKey) }
    }

    private static let speakKey = "conversationSpeakAnswers"
    private static let handsFreeKey = "conversationHandsFree"
    private static let instructions = """
        あなたは簡潔で正確なアシスタントです。日本語で、要点を絞って答えてください。
        答えは音声で読み上げます。Markdown の記号、表、箇条書きは使わず、短い文で答えてください。
        """

    private var session: LanguageModelSession?
    private var task: Task<Void, Never>?
    private var speechToken: Int?
    /// 操作ごとに増える番号。止めた前の操作が、あとから状態を書き換えないようにする
    private var run = 0

    init() {
        speakAnswers = UserDefaults.standard.object(forKey: Self.speakKey) as? Bool ?? true
        handsFree = UserDefaults.standard.bool(forKey: Self.handsFreeKey)
    }

    /// 使えないときの理由（使えるなら nil）。
    var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "この端末は Apple Intelligence に対応していません"
        case .unavailable(.appleIntelligenceNotEnabled):
            return "設定アプリで Apple Intelligence をオンにしてください"
        case .unavailable(.modelNotReady):
            return "モデルを準備しています。しばらくしてからもう一度試してください"
        case .unavailable:
            return "いまは使えません"
        }
    }

    // MARK: - 操作

    /// 文字で聞く。text がなければ入力欄の文章を送る。
    func send(_ text: String? = nil) {
        let prompt = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, unavailableReason == nil else { return }
        if text == nil { draft = "" }
        start {
            await self.answer(prompt)
            // 文字で聞いたあとも、「続けて話す」なら声で続ける
            if self.handsFree, !Task.isCancelled { await self.conversationLoop() }
        }
    }

    /// 声で聞く。話している途中・答えている途中なら、それを止めて聞き始める。
    func listen() {
        guard unavailableReason == nil else { return }
        start { await self.conversationLoop() }
    }

    /// 今の操作を止め、その後始末（マイクの確定など）が済んでから work を始める。
    private func start(_ work: @escaping @MainActor () async -> Void) {
        let previous = task
        stop()
        run += 1
        let mine = run
        // 前の操作の後始末を待つ間も、会話の途中とみなす（yieldToReading で止められるように）
        activity = .thinking
        task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
            if run == mine { activity = .idle }
        }
    }

    /// 聞いている途中なら、そこまでで確定して答えに進む。
    func finishListening() {
        guard activity == .listening else { return }
        Shared.listener.stopMic()
    }

    /// 聞く・答える・読み上げるを、すべて止める。
    func stop() {
        // 後始末が済むまで次の操作を待たせるので、止めた task も残しておく（start）
        task?.cancel()
        if let speechToken { Shared.speaker.cancel(speechToken) }
        speechToken = nil
        if activity == .listening { Shared.listener.stopMic() }
        activity = .idle
    }

    /// ほかの読み上げ（ショートカット、文章のタブ、吹き出しの長押し）に譲る。会話の途中なら止めて、止めた理由を画面に出す。
    /// 止めないと、会話がまた聞き始めたり答え始めたりしたときに、譲った先の読み上げが止まってしまう。
    func yieldToReading() { giveWay("ほかの文章を読み上げるため、会話を止めました") }

    /// 文章のタブで話す・音声ファイルを文字にするのに譲る。
    func yieldToDictation() { giveWay("文章のタブで文字起こしするため、会話を止めました") }

    private func giveWay(_ reason: String) {
        guard activity != .idle else { return }
        stop()
        status = reason
    }

    /// 新しい会話にする（履歴を消し、LLM のセッションも作り直す）。
    func reset() {
        stop()
        session = nil
        messages = []
        status = ""
    }

    // MARK: - 流れ

    private func conversationLoop() async {
        repeat {
            activity = .listening
            status = ""
            guard let heard = await Shared.listener.listenOnce() else {
                if !Task.isCancelled {
                    let reason = Shared.listener.status
                    status = reason.hasPrefix("失敗") ? reason : "聞き取れませんでした"
                }
                return
            }
            guard !Task.isCancelled else { return }
            await answer(heard)
        } while handsFree && !Task.isCancelled
    }

    private func answer(_ prompt: String) async {
        messages.append(Message(role: .user, text: prompt))
        messages.append(Message(role: .assistant, text: ""))
        let index = messages.count - 1
        activity = .thinking
        status = ""

        let speaker = Shared.speaker
        var token: Int?
        if speakAnswers {
            do {
                token = try speaker.beginStream()
            } catch {
                status = "読み上げられません: \(error.localizedDescription)"
            }
        }
        speechToken = token

        do {
            try await stream(prompt, into: index, speaking: token)
        } catch let error as LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = error, !Task.isCancelled {
                // 会話が長くなりすぎたら、新しいセッションで聞き直す（画面の履歴は残す）
                session = nil
                status = "会話が長くなったので、ここから新しい会話として続けます"
                do {
                    try await stream(prompt, into: index, speaking: token)
                } catch {
                    fail(error, token: token)
                    return
                }
            } else {
                fail(error, token: token)
                return
            }
        } catch {
            fail(error, token: token)
            return
        }

        if let token {
            activity = .speaking
            try? await speaker.waitUntilFinished(token)
        }
        speechToken = nil
    }

    private func stream(_ prompt: String, into index: Int, speaking token: Int?) async throws {
        let session = session ?? LanguageModelSession(instructions: Self.instructions)
        self.session = session
        let speaker = Shared.speaker
        var feeder = SentenceFeeder()
        messages[index].text = ""
        for try await partial in session.streamResponse(to: prompt) {
            // 止めたあとは、「新しい会話」で履歴が消えていることがあるので、触らない
            try Task.checkCancellation()
            messages[index].text = partial.content
            // 文末まで届いた文から読み始める
            if let token { speaker.append(feeder.take(from: partial.content, final: false), to: token) }
        }
        try Task.checkCancellation()
        if let token {
            speaker.append(feeder.take(from: messages[index].text, final: true), to: token)
            speaker.endStream(token)
        }
    }

    /// 答えられなかった、または途中で止められた。
    private func fail(_ error: Error, token: Int?) {
        // 空のままの答えは、「考えています…」と出たままになるので消す
        if let last = messages.last, last.role == .assistant, last.text.isEmpty { messages.removeLast() }
        if Task.isCancelled || error is CancellationError {
            if let token { Shared.speaker.cancel(token) }
            return
        }
        status = "答えられませんでした: \(error.localizedDescription)"
        // 途中までの答えは読み上げる
        if let token { Shared.speaker.endStream(token) }
        speechToken = nil
    }
}
