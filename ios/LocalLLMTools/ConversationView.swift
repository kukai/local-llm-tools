import SwiftUI

/// 会話画面。マイクのボタンで話しかけると、答えが吹き出しに出て、読み上げられる。文字でも聞ける。
struct ConversationView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var conversation: ConversationModel
    @EnvironmentObject private var listener: ListenModel
    @EnvironmentObject private var speaker: SpeakModel
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let reason = conversation.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.yellow.opacity(0.2))
                }
                history
                Divider()
                controls
            }
            .shortcutReadingBar()
            .navigationTitle("会話")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        conversation.speakAnswers.toggle()
                    } label: {
                        Label(conversation.speakAnswers ? "答えを読み上げる" : "答えを読み上げない",
                              systemImage: conversation.speakAnswers ? "speaker.wave.2.fill" : "speaker.slash")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("読み上げの設定", systemImage: "gearshape") {
                        typing = false
                        state.showingSettings = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新しい会話", systemImage: "square.and.pencil") { conversation.reset() }
                        .disabled(conversation.messages.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") { typing = false }
                }
            }
        }
    }

    // MARK: - 履歴

    private var history: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if conversation.messages.isEmpty, conversation.activity == .idle {
                        Text("マイクのボタンを押して話しかけてください。下の欄に書いて聞くこともできます。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                    ForEach(conversation.messages) { message in
                        bubble(message)
                    }
                    if conversation.activity == .listening {
                        let heard = listener.session + listener.partial
                        bubble(.init(role: .user, text: heard.isEmpty ? "聞いています…" : heard), live: true)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversation.messages.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: listener.partial) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private func bubble(_ message: ConversationModel.Message, live: Bool = false) -> some View {
        let user = message.role == .user
        let thinking = !user && message.text.isEmpty
        return HStack {
            if user { Spacer(minLength: 40) }
            Text(thinking ? "考えています…" : message.text)
                .foregroundStyle(live || thinking ? .secondary : (user ? Color.white : Color.primary))
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(user ? (live ? Color.accentColor.opacity(0.4) : Color.accentColor) : Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 16))
                .contextMenu {
                    if !message.text.isEmpty, !live {
                        Button("コピー", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                        Button("読み上げる", systemImage: "speaker.wave.2") { state.readAloud(message.text) }
                            .disabled(speaker.unavailableReason != nil || speaker.referenceBusy)
                    }
                }
            if !user { Spacer(minLength: 40) }
        }
    }

    // MARK: - 操作

    private var controls: some View {
        VStack(spacing: 10) {
            if let line = statusLine {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            HStack(alignment: .center, spacing: 16) {
                Toggle(isOn: $conversation.handsFree) {
                    Label("続けて話す", systemImage: "repeat")
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .accessibilityHint("答えを読み終えたら、また聞き始めます")
                mainButton
                Button("止める", systemImage: "stop.fill") { conversation.stop() }
                    .labelStyle(.iconOnly)
                    .disabled(conversation.activity == .idle)
            }
            HStack(alignment: .bottom) {
                TextField("文字で聞く", text: $conversation.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { send() }
                if !conversation.draft.isEmpty {
                    Button("クリア", systemImage: "xmark.circle") { conversation.draft = "" }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                Button("送る", systemImage: "arrow.up.circle.fill") { send() }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .disabled(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || conversation.unavailableReason != nil)
            }
        }
        .padding()
    }

    /// 真ん中の大きいボタン。待っているときは話し始め、聞いているときはそこで確定し、
    /// 考えている・読み上げているときは、それを止めて聞き始める（割り込み）。
    private var mainButton: some View {
        let listening = conversation.activity == .listening
        return Button {
            typing = false
            if listening { conversation.finishListening() } else { conversation.listen() }
        } label: {
            Image(systemName: listening ? "waveform" : "mic.fill")
                .font(.system(size: 30, weight: .semibold))
                .frame(width: 72, height: 72)
                .foregroundStyle(.white)
                .background(listening ? Color.red : Color.accentColor, in: Circle())
                .symbolEffect(.variableColor.iterative, isActive: listening)
        }
        .accessibilityLabel(listening ? "話し終えた" : "話しかける")
        .disabled(conversation.unavailableReason != nil)
    }

    private var statusLine: String? {
        if !conversation.status.isEmpty { return conversation.status }
        switch conversation.activity {
        case .idle: return conversation.handsFree ? "「続けて話す」がオンです。答えを読み終えたら、また聞きます" : nil
        // 話せるようになるまでは、マイクの準備やモデルの取得の様子を出す
        case .listening: return listener.status == ListenModel.ready ? "聞いています。黙ると送ります" : listener.status
        case .thinking: return "考えています…"
        case .speaking: return speaker.paused ? "一時停止しています" : "読み上げています"
        }
    }

    private func send() {
        typing = false
        conversation.send()
    }
}
