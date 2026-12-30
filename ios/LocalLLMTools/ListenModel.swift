import AVFoundation
import Speech
import SwiftUI

/// 文字起こし。iOS 26 の SpeechAnalyzer / SpeechTranscriber で、端末の中で文字にする。
/// 文章のタブの文章に足していくほか、会話画面のために「1 回だけ聞いて、黙ったら止まる」聞き方もする。
@MainActor
final class ListenModel: ObservableObject {
    /// いま（または最後に）聞いている回の、確定した文字
    @Published private(set) var session = ""
    @Published private(set) var partial = ""
    @Published private(set) var status = ""
    @Published private(set) var working = false
    @Published private(set) var recording = false

    private let locale = Locale(identifier: "ja-JP")
    private var task: Task<Void, Never>?
    private var micEngine: AVAudioEngine?
    private var feeder: AsyncStream<AnalyzerInput>.Continuation?
    private var stopper: AsyncStream<Void>.Continuation?
    private var stopRequested = false
    /// 確定した文字を文章のタブにも足すか（会話画面で聞くときは足さない）
    private var keep = true
    /// いま（または最後に）聞いている回が、文章のタブのためのものか（会話画面で聞いているだけなら false）
    private(set) var forText = true
    /// この回で最初に足すときは、前の結果と改行で区切る
    private var separate = false
    /// 最後に文字が増えた（＝話していた）時刻。黙ったら止めるのに使う
    private var lastHeard = Date.distantPast
    private var monitor: Task<Void, Never>?

    /// 話し終えてから、この秒数だけ新しい文字が出なければ止める
    private static let silenceSeconds = 1.6
    /// 話し始めないまま、この秒数がたったら止める
    private static let waitSeconds = 8.0
    /// マイクの準備ができて、話せるようになったときの status
    static let ready = "話してください"
    private static let released = "文章が入れ替わったので、ファイルの文字起こしを止めました"

    init() {
        // 読み上げなどほかの使い道が始まったら、録音は確定して止める
        Shared.audio.register(.listening, .init(stop: { [weak self] in self?.stopMic() },
                                                pause: { [weak self] in self?.stopMic(); return false },
                                                resume: {}))
    }

    /// 文字を足していく先（文章のタブの文章）。録音やファイルごとに改行で区切る
    private var transcript: String {
        get { Shared.state.text }
        set { Shared.state.text = newValue }
    }

    /// 文章のタブの文章に、話した文字やファイルの文字を足しているところか
    var dictating: Bool { working && forText }

    var fullText: String { transcript + (keep ? partial : "") }

    /// 文章が別のものに入れ替わる。聞いている途中なら、残りは新しい文章に足さない。
    /// ファイルの文字起こしは、続けても結果の行き先がないので止める。
    func release() {
        keep = false
        if working, !recording { task?.cancel() }
    }

    /// 聞いている回や文字起こしの、後始末まで終わるのを待つ。
    func waitUntilFinished() async { await task?.value }

    func clearStatus() {
        if !working { status = "" }
    }

    private func beginSession(keep: Bool) {
        self.keep = keep
        forText = keep
        session = ""
        partial = ""
        separate = !transcript.isEmpty && !transcript.hasSuffix("\n")
        lastHeard = .distantPast
    }

    private func makeTranscriber(volatile: Bool) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable else {
            throw ListenError("この端末では文字起こしを使えません")
        }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw ListenError("文字起こしできない言語です")
        }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                            reportingOptions: volatile ? [.volatileResults] : [],
                                            attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            status = "文字起こしのモデルを取得しています…"
            try await request.downloadAndInstall()
        }
        return transcriber
    }

    private func collect(_ transcriber: SpeechTranscriber) -> Task<Void, Error> {
        Task { @MainActor in
            for try await result in transcriber.results {
                // 止めた回の残りを、次の回に足さない
                guard !Task.isCancelled else { return }
                let text = String(result.text.characters)
                // 文字が変わったときだけ「話している」とみなす（話し終えたあとの確定では延ばさない）
                if text != partial, !text.isEmpty { lastHeard = .now }
                if result.isFinal {
                    session += text
                    if keep {
                        if separate, !text.isEmpty {
                            transcript += "\n"
                            separate = false
                        }
                        transcript += text
                    }
                    partial = ""
                } else {
                    partial = text
                }
            }
        }
    }

    // MARK: - ファイル

    func transcribe(file url: URL) {
        guard !working else { return }
        working = true
        beginSession(keep: true)
        status = "文字起こししています…"
        task = Task {
            defer { working = false }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let file = try AVAudioFile(forReading: url)
                let transcriber = try await makeTranscriber(volatile: false)
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let collector = collect(transcriber)
                defer { collector.cancel() }
                do {
                    if let last = try await analyzer.analyzeSequence(from: file) {
                        try await analyzer.finalizeAndFinish(through: last)
                    } else {
                        await analyzer.cancelAndFinishNow()
                    }
                } catch {
                    await analyzer.cancelAndFinishNow()
                    throw error
                }
                try await collector.value
                status = keep ? "完了しました" : Self.released
            } catch {
                status = keep ? "失敗しました: \(error.localizedDescription)" : Self.released
            }
        }
    }

    // MARK: - マイク

    /// マイクで聞き始める。autoStop なら、話し終えて黙ったところで止まる。
    /// keep が false なら、結果を文章のタブには足さない（session にだけ入る）。
    func startMic(autoStop: Bool = false, keep: Bool = true) {
        guard !working else { return }
        working = true
        recording = true
        stopRequested = false
        stopper = nil
        beginSession(keep: keep)
        status = "準備しています…"
        task = Task {
            defer {
                working = false
                recording = false
                monitor?.cancel()
                monitor = nil
                Shared.audio.end(.listening)
            }
            do {
                guard await AVAudioApplication.requestRecordPermission() else {
                    throw ListenError("マイクの使用が許可されていません（設定アプリで許可してください）")
                }
                let transcriber = try await makeTranscriber(volatile: true)
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                    throw ListenError("文字起こしに使える音声の形式がありません")
                }
                // 準備している間に止められていたら、ほかの読み上げを止めてしまわないよう、マイクを始めない
                try Task.checkCancellation()
                try Shared.audio.begin(.listening)

                let collector = collect(transcriber)
                defer { collector.cancel() }
                let (inputs, feeder) = AsyncStream<AnalyzerInput>.makeStream()
                self.feeder = feeder
                let engine = AVAudioEngine()
                micEngine = engine
                let input = engine.inputNode
                let micFormat = input.outputFormat(forBus: 0)
                guard micFormat.sampleRate > 0, let converter = AVAudioConverter(from: micFormat, to: format) else {
                    throw ListenError("マイクの音声を読めません")
                }
                input.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
                    let ratio = format.sampleRate / micFormat.sampleRate
                    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
                    guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
                    nonisolated(unsafe) var consumed = false
                    var error: NSError?
                    converter.convert(to: out, error: &error) { _, status in
                        if consumed {
                            status.pointee = .noDataNow
                            return nil
                        }
                        consumed = true
                        status.pointee = .haveData
                        return buffer
                    }
                    if error == nil, out.frameLength > 0 { feeder.yield(AnalyzerInput(buffer: out)) }
                }
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                try await analyzer.start(inputSequence: inputs)
                try Task.checkCancellation()
                engine.prepare()
                try engine.start()
                status = Self.ready
                if autoStop { monitor = watchSilence() }

                // 止める操作（stopMic）の合図まで待つ
                let (stops, stopper) = AsyncStream<Void>.makeStream()
                self.stopper = stopper
                if stopRequested { stopper.finish() }
                for await _ in stops { break }
                stopEngine()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                try await collector.value
                status = "完了しました"
            } catch {
                status = Task.isCancelled ? "止めました" : "失敗しました: \(error.localizedDescription)"
                stopEngine()
            }
        }
    }

    /// 1 回だけ聞いて、黙ったら止まり、聞き取った文字を返す。聞けなかったら nil（理由は status）。
    /// 呼んだ側の Task が止められたら、その時点までの分で確定する。
    func listenOnce() async -> String? {
        // 文章のタブで録音中なら、そちらを確定させてから聞く（ファイルの文字起こし中は待たない）
        if recording {
            stopMic()
            await task?.value
        }
        guard !working else {
            status = "失敗しました: ファイルを文字起こししている間は聞けません"
            return nil
        }
        startMic(autoStop: true, keep: false)
        let task = self.task
        await withTaskCancellationHandler {
            await task?.value
        } onCancel: {
            Task { @MainActor in self.stopMic() }
        }
        let heard = session.trimmingCharacters(in: .whitespacesAndNewlines)
        return heard.isEmpty ? nil : heard
    }

    private func watchSilence() -> Task<Void, Never> {
        let started = Date.now
        return Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.recording else { return }
                let heardAny = self.lastHeard != .distantPast
                let quiet = heardAny ? Date.now.timeIntervalSince(self.lastHeard) > Self.silenceSeconds
                                     : Date.now.timeIntervalSince(started) > Self.waitSeconds
                if quiet {
                    self.stopMic()
                    return
                }
            }
        }
    }

    func stopMic() {
        guard recording, !stopRequested else { return }
        status = "確定しています…"
        stopRequested = true
        // マイクはここで放す。文字の確定を待つ間に、ほかの読み上げが音を出し始められるように
        stopEngine()
        if let stopper {
            stopper.finish()
            self.stopper = nil
        } else {
            // まだ準備の途中（モデルの取得など）なら、終わるのを待たずにやめる
            task?.cancel()
        }
    }

    private func stopEngine() {
        micEngine?.inputNode.removeTap(onBus: 0)
        micEngine?.stop()
        micEngine = nil
        feeder?.finish()
        feeder = nil
    }
}

struct ListenError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
