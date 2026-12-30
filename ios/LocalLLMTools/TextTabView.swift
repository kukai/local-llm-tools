import SwiftUI
import Translation
import UniformTypeIdentifiers

/// 文章のタブ。1 つの欄に、書く・貼り付ける・話す・音声ファイルのどれでも文章を入れて、読み上げる・翻訳する・会話で聞く。
/// 共有やショートカットで読み上げた文章も、ここに入る。
struct TextTabView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var speaker: SpeakModel
    @EnvironmentObject private var listener: ListenModel
    @EnvironmentObject private var translator: TranslateModel
    @FocusState private var editing: Bool
    @State private var importing = false

    private var empty: Bool { state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                inputSection
                speakSection
                Section {
                    Button("翻訳する", systemImage: "translate") {
                        editing = false
                        translator.translate(state.text)
                    }
                    .disabled(empty || listener.dictating || translator.working)
                    Button("会話で聞く", systemImage: "bubble.left.and.text.bubble.right") {
                        editing = false
                        state.converse(state.text)
                    }
                    .disabled(empty || listener.dictating || Shared.conversation.unavailableReason != nil)
                    Button("コピー", systemImage: "doc.on.doc") { UIPasteboard.general.string = state.text }
                        .disabled(empty)
                }
                if translator.active { translationSection }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("文章")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("読み上げの設定", systemImage: "gearshape") { openSettings() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") { editing = false }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result { state.transcribe(file: url) }
            }
            .translationTask(translator.configuration) { session in
                await translator.run(session)
            }
        }
    }

    // MARK: - 文章を入れる

    private var inputSection: some View {
        Section {
            if listener.dictating {
                Text(listener.fullText.isEmpty ? "ここに文字が出ます" : listener.fullText)
                    .foregroundStyle(listener.fullText.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
            } else {
                TextEditor(text: $state.text)
                    .focused($editing)
                    .frame(minHeight: 160)
            }
            HStack {
                Button("貼り付け", systemImage: "doc.on.clipboard") {
                    if let text = UIPasteboard.general.string { state.replaceText(text) }
                }
                .disabled(listener.dictating)
                if listener.dictating, listener.recording {
                    Button("止める", systemImage: "stop.fill") { listener.stopMic() }
                        .tint(.red)
                } else {
                    Button("話す", systemImage: "mic.fill") {
                        editing = false
                        state.dictate()
                    }
                    .disabled(listener.dictating)
                }
                Button("音声ファイル", systemImage: "waveform") {
                    editing = false
                    importing = true
                }
                .disabled(listener.dictating)
                Button("クリア", systemImage: "xmark.circle") { state.clearText() }
                    .disabled(listener.dictating || (state.text.isEmpty && !translator.active))
            }
            // Form の 1 行に並べたボタンは、borderless にしないと 1 つのボタンとして押される
            .buttonStyle(.borderless)
            .labelStyle(StackedLabelStyle())
            if listener.forText, !listener.status.isEmpty {
                Text(listener.status).font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text("話した文章と音声ファイルの文章は、今の文章の後ろに足します。")
        }
    }

    // MARK: - 読み上げ

    private var speakSection: some View {
        Section {
            if let reason = speaker.unavailableReason {
                Label(reason, systemImage: "exclamationmark.triangle")
                Button("設定を開く", systemImage: "gearshape") { openSettings() }
            } else {
                playback
            }
            if !speaker.status.isEmpty {
                Text(speaker.status).font(.footnote).foregroundStyle(.secondary)
            }
            Button { openSettings() } label: {
                LabeledContent("声と速さ", value: speaker.voiceSummary)
            }
            .tint(.primary)
        }
    }

    @ViewBuilder private var playback: some View {
        switch speaker.phase {
        case .idle:
            Button("読み上げる", systemImage: "play.fill") {
                editing = false
                speaker.speak(state.text)
            }
            .disabled(empty || listener.dictating || speaker.referenceBusy)
        case .loading, .speaking:
            if speaker.phase == .speaking {
                Button(speaker.paused ? "再開" : "一時停止",
                       systemImage: speaker.paused ? "play.fill" : "pause.fill") { speaker.togglePause() }
                Button("\(SpeakModel.rewindSeconds) 秒戻る", systemImage: "gobackward.10") { speaker.rewind() }
            }
            Button("止める", systemImage: "stop.fill", role: .destructive) { speaker.stop() }
            if speaker.phase == .loading {
                ProgressView(speaker.engine == .irodori ? "モデルを読み込んでいます（初回は数十秒）" : "chibi を準備しています")
            }
        }
    }

    private func openSettings() {
        editing = false
        state.showingSettings = true
    }

    // MARK: - 訳

    private var translationSection: some View {
        Section {
            if translator.working { ProgressView() }
            if !translator.output.isEmpty {
                Text(translator.output)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                // 訳はこの画面に見えているので、上の文章とは入れ替えずに読み上げる
                Button("訳を読み上げる", systemImage: "speaker.wave.2") { speaker.speak(translator.output) }
                    .disabled(speaker.busy || speaker.unavailableReason != nil || speaker.referenceBusy)
                Button("訳をコピー", systemImage: "doc.on.doc") { UIPasteboard.general.string = translator.output }
            }
            if !translator.status.isEmpty {
                Text(translator.status).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("訳（\(translator.direction)）")
        } footer: {
            Text("言語は自動で判定します。日本語は英語に、それ以外は日本語に訳します。初めての言語の組み合わせでは、翻訳用のデータの取得を求められることがあります。")
        }
    }
}

/// アイコンの下に名前を小さく出し、横に等間隔で並べる。
private struct StackedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.title3)
            configuration.title.font(.caption2).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
