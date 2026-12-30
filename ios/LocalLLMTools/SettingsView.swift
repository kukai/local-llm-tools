import IrodoriTTSV5
import SwiftUI
import UniformTypeIdentifiers

/// 読み上げの設定（エンジン、声、速さ、参照音声、Irodori のモデル）。会話と文章のどちらのタブからも開ける。
struct SettingsView: View {
    @EnvironmentObject private var speaker: SpeakModel
    @EnvironmentObject private var conversation: ConversationModel
    @Environment(\.dismiss) private var dismiss
    @State private var importingReference = false

    var body: some View {
        NavigationStack {
            Form {
                engineSection
                Section("速さ \(String(format: "%.2f", speaker.speed))×") {
                    Slider(value: $speaker.speed, in: 0.5...2.0, step: 0.05)
                }
                if speaker.engine == .irodori {
                    if speaker.irodoriModel != .installed { modelSection }
                    referenceSection
                }
            }
            .navigationTitle("読み上げの設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
            // 録音を止めるボタンはここにしかないので、閉じたら録音を終えて取り込む
            .onDisappear { speaker.finishRecordingReference() }
            .fileImporter(isPresented: $importingReference, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result { speaker.importReference(from: url) }
            }
        }
    }

    private var engineSection: some View {
        Section {
            Picker("エンジン", selection: $speaker.engine) {
                ForEach(SpeakModel.Engine.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(speaker.busy)
            if speaker.engine == .chibi {
                Picker("声", selection: $speaker.chibiVoice) {
                    ForEach(ChibiEngine.voices, id: \.self) { Text($0).tag($0) }
                }
                .disabled(speaker.busy)
            }
        } header: {
            Text("読み上げのエンジン")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                switch speaker.engine {
                case .irodori:
                    Text("Irodori は声の質が高く、参照音声で声を変えられます。モデル（約 1.57 GB）の取得が要ります。ショートカットの「テキストを読み上げる」は、アプリを開いて読みます。")
                case .chibi:
                    Text("chibi は軽く、アプリに入っているモデル（約 10 MB）ですぐ読み上げます。声は mio と yamato から選びます。日本語の文を読みます。ショートカットの「テキストを読み上げる」は、アプリを開かずに読みます。")
                }
                if speaker.busy { Text("エンジンと声は、読み上げが終わると変えられます。") }
            }
        }
    }

    private var modelSection: some View {
        Section("Irodori のモデル") {
            if case .downloading(let fraction) = speaker.irodoriModel {
                ProgressView(value: fraction) { Text("取得中 \(Int(fraction * 100))%") }
            } else {
                Button("モデルを取得（約 1.57 GB）", systemImage: "arrow.down.circle") { speaker.downloadModel() }
            }
            if !speaker.status.isEmpty {
                Text(speaker.status).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// 録音や取り込みを始められるか。会話の途中で始めると、会話のマイクや読み上げが止まってしまう
    private var canAddReference: Bool {
        !speaker.busy && !speaker.referenceBusy && speaker.irodoriModel == .installed && conversation.activity == .idle
    }

    private var referenceSection: some View {
        Section {
            Picker("声", selection: Binding(get: { speaker.selectedReferenceID },
                                            set: { speaker.selectReference($0) })) {
                Text("指定しない").tag(UUID?.none)
                ForEach(speaker.references) { reference in
                    Text("\(reference.title)（\(Int(reference.seconds.rounded())) 秒）").tag(UUID?.some(reference.id))
                }
            }
            if speaker.recordingReference {
                Button("録音を終わる", systemImage: "stop.circle.fill", role: .destructive) {
                    speaker.finishRecordingReference()
                }
            } else {
                Button("録音して追加", systemImage: "mic.circle") { speaker.startRecordingReference() }
                    .disabled(!canAddReference)
                Button("ファイルから追加", systemImage: "square.and.arrow.down") { importingReference = true }
                    .disabled(!canAddReference)
            }
            if let selected = speaker.selectedReference {
                Button("「\(selected.title)」を削除", systemImage: "trash", role: .destructive) {
                    speaker.removeReference(selected)
                }
                .disabled(speaker.busy || speaker.referenceBusy)
            }
            if speaker.referenceBusy { ProgressView() }
            if !speaker.referenceMessage.isEmpty {
                Text(speaker.referenceMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("参照音声（声の見本）")
        } footer: {
            Text("他の人の声を再現するには、本人の明示的な同意と、録音の利用許可が必要です。指定しないときは、最初の文の声に残りの文をそろえます。")
        }
    }
}
