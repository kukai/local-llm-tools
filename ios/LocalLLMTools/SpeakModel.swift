import AVFoundation
import IrodoriTTSV5
import MediaPlayer
import SwiftUI
import UIKit

/// 読み上げ。文ごとに合成し、できた順に再生する。
/// 合成するエンジンは、Irodori-TTS v5 Small MF（INT8、Core ML）か chibi-tts（WebAssembly、アプリに同梱）から選ぶ。
/// 読み上げる文はキューに積む。LLM の答えのように、あとから文を足していくこともできる。
@MainActor
final class SpeakModel: ObservableObject {
    enum Engine: String, CaseIterable, Identifiable {
        case chibi
        case irodori
        var id: String { rawValue }

        var title: String {
            switch self {
            case .irodori: "Irodori"
            case .chibi: "chibi"
            }
        }
    }

    /// Irodori のモデル（アプリ内で取得する）
    enum ModelState: Equatable {
        case missing
        case downloading(Double)
        case installed
    }

    enum Phase: Equatable {
        case idle
        case loading
        case speaking
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var irodoriModel: ModelState = .missing
    /// 既定は chibi（すぐ使える）。Irodori はモデルを取得してから選ぶ
    @Published var engine: Engine = .chibi {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: Self.engineKey) }
    }
    /// chibi の声（mio か yamato）
    @Published var chibiVoice: String = ChibiEngine.defaultVoice {
        didSet { UserDefaults.standard.set(chibiVoice, forKey: Self.chibiVoiceKey) }
    }
    @Published private(set) var status = ""
    /// 最後の読み上げが失敗で終わったか（理由は status）
    private(set) var failed = false
    /// ロック画面などから一時停止している
    @Published private(set) var paused = false
    @Published var speed: Float = 1.25 {
        didSet { timePitch.rate = speed }
    }

    // 参照音声
    @Published private(set) var references: [IrodoriV5Reference] = []
    @Published private(set) var selectedReferenceID: UUID?
    @Published private(set) var referenceBusy = false
    @Published private(set) var recordingReference = false
    @Published private(set) var referenceMessage = ""

    /// 画面が前面にあるか。GPU を使う合成は、バックグラウンドでは OS に拒否される。
    var appActive = true

    private static let kind = IrodoriV5ModelKind.mfInt8
    private static let selectedKey = "selectedReferenceID"
    private static let engineKey = "speakEngine"
    private static let chibiVoiceKey = "chibiVoice"
    /// 最後の読み上げからこの時間 chibi を使わなければ、WebView を閉じてメモリを返す
    private static let chibiIdle = Duration.seconds(5 * 60)
    private static let chibiMissing = ChibiEngine.missingReason(root: ChibiEngine.bundled)
    private let store: IrodoriV5ModelStore
    private let library: IrodoriV5ReferenceLibrary
    private var irodori: IrodoriV5Engine?
    private var chibi: ChibiEngine?
    private var chibiUnload: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?

    // 読み上げのキュー
    /// 読み上げる単位（文、または文のまとまり）
    private var pending: [String] = []
    /// まだ文が足される
    private var inputOpen = false
    private var inputSignal: AsyncStream<Void>.Continuation?
    /// 読み上げごとに増える番号。古い読み上げの後始末や、古い相手からの追加を見分ける
    private var generation = 0
    private var nowPlayingTitle = ""
    /// アプリが裏にいる間も声を作る読み上げか（ショートカットの「テキストを読み上げる」から chibi で始めたもの）
    private var inBackground = false
    /// 裏で声を作るのに続けて失敗した回数。多ければあきらめて、前面に戻るのを待つ
    private var backgroundFailures = 0
    private static let maxBackgroundFailures = 3

    // 巻き戻し
    /// 巻き戻しのボタンで戻す秒数（聞こえる速さで数える）
    static let rewindSeconds = 10
    /// 再生し終えた音も、この秒数までは巻き戻せるように取っておく
    private static let keepSeconds = 3 * 60
    /// 再生に積んだ音
    private var timeline = PlaybackTimeline()
    /// 一時停止したときの、プレーヤーの時刻
    private var pausedFrame = 0

    private let audio = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    /// 再生の形式。エンジンごとにサンプリング周波数が違うので、読み上げを始めるときに合わせる
    private var format = AVAudioFormat(standardFormatWithSampleRate: Double(IrodoriV5Audio.sampleRate), channels: 1)!

    /// 合成に使うもの。読み上げを始めるときに決める
    private enum Backend {
        case irodori(IrodoriV5Engine, reference: URL?)
        case chibi(ChibiEngine, voice: String)
    }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = support.appendingPathComponent("LocalLLMTools")
        store = IrodoriV5ModelStore(directory: root.appendingPathComponent("Models"))
        library = IrodoriV5ReferenceLibrary(root: root.appendingPathComponent("References"))
        audio.attach(player)
        audio.attach(timePitch)
        audio.connect(player, to: timePitch, format: format)
        audio.connect(timePitch, to: audio.mainMixerNode, format: format)
        if store.installed(Self.kind) != nil { irodoriModel = .installed }
        engine = UserDefaults.standard.string(forKey: Self.engineKey).flatMap(Engine.init) ?? .chibi
        chibiVoice = UserDefaults.standard.string(forKey: Self.chibiVoiceKey)
            .flatMap { ChibiEngine.voices.contains($0) ? $0 : nil } ?? ChibiEngine.defaultVoice
        // ショートカットから、画面を出さずに起動することがある
        appActive = UIApplication.shared.applicationState != .background
        reloadReferences()
        if let saved = UserDefaults.standard.string(forKey: Self.selectedKey),
           let id = UUID(uuidString: saved), references.contains(where: { $0.id == id }) {
            selectedReferenceID = id
        }
        Shared.audio.register(.playback, .init(stop: { [weak self] in self?.stop() },
                                               pause: { [weak self] in self?.pause() ?? false },
                                               resume: { [weak self] in self?.resume() }))
        Shared.audio.register(.recordingReference, .init(stop: { [weak self] in self?.finishRecordingReference() },
                                                         pause: { [weak self] in self?.finishRecordingReference(); return false },
                                                         resume: {}))
        setUpRemoteCommands()
    }

    var busy: Bool { phase == .loading || phase == .speaking }

    /// 選んでいるエンジンで読み上げられない理由（読み上げられるなら nil）
    var unavailableReason: String? {
        switch engine {
        case .irodori:
            switch irodoriModel {
            case .missing: "Irodori のモデルがまだありません（読み上げの設定で取得するか、chibi を選んでください）"
            case .downloading: "Irodori のモデルを取得しています"
            case .installed: nil
            }
        case .chibi:
            Self.chibiMissing
        }
    }
    var selectedReference: IrodoriV5Reference? { references.first { $0.id == selectedReferenceID } }

    /// 今の声と速さのひとこと（例: chibi・yamato・1.25×）
    var voiceSummary: String {
        let voice = switch engine {
        case .irodori: selectedReference.map { "\($0.title)" } ?? "声の指定なし"
        case .chibi: chibiVoice
        }
        return "\(engine.title)・\(voice)・\(String(format: "%.2f", speed))×"
    }

    // MARK: - モデル

    func downloadModel() {
        guard irodoriModel == .missing else { return }
        irodoriModel = .downloading(0)
        status = "モデルを取得しています（約 1.57 GB）"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await store.install(Self.kind) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, case .downloading = self.irodoriModel else { return }
                        self.irodoriModel = .downloading(progress.fraction)
                    }
                }
                irodoriModel = .installed
                status = "モデルを取得しました"
            } catch {
                irodoriModel = .missing
                status = "取得に失敗しました: \(error.localizedDescription)"
            }
        }
    }

    private func currentEngine() -> IrodoriV5Engine? {
        if let irodori { return irodori }
        guard let pack = store.installed(Self.kind) else { return nil }
        let engine = IrodoriV5Engine(modelDirectory: pack.directory, referenceLibrary: library)
        irodori = engine
        return engine
    }

    private func chibiEngine() -> ChibiEngine? {
        if let chibi { return chibi }
        guard let root = ChibiEngine.bundled else { return nil }
        let engine = ChibiEngine(root: root)
        chibi = engine
        return engine
    }

    // MARK: - 参照音声

    private func reloadReferences() {
        references = (try? library.list()) ?? []
    }

    func selectReference(_ id: UUID?) {
        selectedReferenceID = id
        UserDefaults.standard.set(id?.uuidString, forKey: Self.selectedKey)
    }

    /// ファイル（WAV・M4A・MP3 など）から参照音声を追加する。30 秒を超える分は切り捨てる。
    func importReference(from url: URL) {
        guard !busy, !referenceBusy, let engine = currentEngine() else { return }
        referenceBusy = true
        referenceMessage = "参照音声を読み込んでいます…（初回はモデルの準備に時間がかかります）"
        Task {
            defer { referenceBusy = false }
            do {
                let (item, clipped) = try await engine.importReference(from: url)
                reloadReferences()
                selectReference(item.id)
                referenceMessage = clipped ? "先頭の 30 秒を使いました" : "追加しました"
            } catch {
                referenceMessage = "追加できません: \(error.localizedDescription)"
            }
        }
    }

    /// マイクで録音して参照音声にする（最長 30 秒）。
    func startRecordingReference() {
        guard !busy, !referenceBusy, !recordingReference else { return }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                referenceMessage = "マイクの使用が許可されていません（設定アプリで許可してください）"
                return
            }
            do {
                try Shared.audio.begin(.recordingReference)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("reference-recording.m4a")
                try? FileManager.default.removeItem(at: url)
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                ]
                let recorder = try AVAudioRecorder(url: url, settings: settings)
                guard recorder.record(forDuration: TimeInterval(IrodoriV5Audio.referenceLimitSeconds)) else {
                    throw IrodoriV5Error.input("録音を始められません")
                }
                self.recorder = recorder
                recordingURL = url
                recordingReference = true
                referenceMessage = "録音しています（最長 30 秒）"
                // 30 秒で自動的に止まったときも取り込む
                while recorder.isRecording { try await Task.sleep(for: .milliseconds(200)) }
                if recordingReference { finishRecordingReference() }
            } catch {
                recordingReference = false
                Shared.audio.end(.recordingReference)
                referenceMessage = "録音できません: \(error.localizedDescription)"
            }
        }
    }

    func finishRecordingReference() {
        guard recordingReference, let url = recordingURL else { return }
        recorder?.stop()
        recorder = nil
        recordingReference = false
        recordingURL = nil
        Shared.audio.end(.recordingReference)
        importReference(from: url)
    }

    func removeReference(_ reference: IrodoriV5Reference) {
        guard !busy, !referenceBusy else { return }
        do {
            if let irodori {
                Task { try? await irodori.removeReference(reference); reloadReferences() }
            } else {
                try FileManager.default.removeItem(at: library.url(for: reference).deletingLastPathComponent())
                reloadReferences()
            }
            if selectedReferenceID == reference.id { selectReference(nil) }
        } catch {
            referenceMessage = "削除できません: \(error.localizedDescription)"
        }
    }

    // MARK: - 読み上げ

    /// 画面のボタンから、文章を読み上げる。読み上げ中や会話の途中なら止めて、新しい文章に替える。始められたら true。
    @discardableResult
    func speak(_ text: String) -> Bool {
        let chunks = groupChunks(splitSentences(text))
        guard !chunks.isEmpty, let token = try? beginStream() else { return false }
        Shared.conversation.yieldToReading()
        append(chunks, to: token)
        endStream(token)
        return true
    }

    /// 文をあとから足していく読み上げを始め、その番号を返す。読み上げ中なら止めて替える。
    /// 読み上げられないときは、理由をエラーで返す。
    /// inBackground なら、アプリが裏にいる間も声を作る（chibi だけ。Irodori は GPU を使うので、裏では OS に断られる）。
    func beginStream(inBackground: Bool = false) throws -> Int {
        if referenceBusy || recordingReference { throw SpeakError("参照音声を処理しているので、読み上げられません") }
        if let reason = unavailableReason { throw SpeakError(reason) }
        let backend: Backend
        switch engine {
        case .irodori:
            guard let irodori = currentEngine() else { throw SpeakError("Irodori のモデルを開けません") }
            backend = .irodori(irodori, reference: selectedReference.map { library.url(for: $0) })
        case .chibi:
            guard let chibi = chibiEngine() else { throw SpeakError("chibi を開けません") }
            backend = .chibi(chibi, voice: chibiVoice)
        }
        chibiUnload?.cancel()
        self.inBackground = inBackground && engine == .chibi
        backgroundFailures = 0
        let previous = task
        previous?.cancel()
        generation += 1
        let token = generation
        pending = []
        inputOpen = true
        inputSignal?.finish()
        let (signals, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        inputSignal = signal
        nowPlayingTitle = ""
        phase = .loading
        paused = false
        status = ""
        failed = false
        // 前の読み上げの後始末（再生の停止など）が済んでから始める
        task = Task {
            await previous?.value
            await run(token: token, signals: signals, backend: backend)
        }
        return token
    }

    /// 読み上げる文を足す。別の読み上げに替わったあとなら何もしない。
    func append(_ sentences: [String], to token: Int) {
        guard token == generation, inputOpen else { return }
        let units = sentences.map(speakableText).filter { !$0.isEmpty }
        guard !units.isEmpty else { return }
        pending += units
        if nowPlayingTitle.isEmpty {
            nowPlayingTitle = String(units[0].prefix(40))
            updateNowPlaying()
        }
        inputSignal?.yield()
    }

    /// もう文を足さないと伝える。キューに残った分を読み終えたら止まる。
    func endStream(_ token: Int) {
        guard token == generation, inputOpen else { return }
        inputOpen = false
        inputSignal?.yield()
    }

    /// その番号の読み上げが続いているか。
    func isReading(_ token: Int) -> Bool { token == generation && busy }

    /// その番号の読み上げが終わる（止められる、別の読み上げに替わる）まで待つ。
    func waitUntilFinished(_ token: Int) async throws {
        while token == generation, busy {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// その番号の読み上げがまだ続いていれば止める。
    func cancel(_ token: Int) {
        if token == generation, busy { stop() }
    }

    func stop() {
        inputOpen = false
        pending = []
        inputSignal?.finish()
        task?.cancel()
        player.stop()
    }

    /// 一時停止したら true。
    @discardableResult
    func pause() -> Bool {
        guard busy, !paused else { return false }
        pausedFrame = currentFrame
        player.pause()
        paused = true
        updateNowPlaying()
        return true
    }

    func resume() {
        guard busy, paused else { return }
        do {
            // 電話などの割り込みのあとは、エンジンが止まっている
            if !audio.isRunning { try audio.start() }
        } catch {
            status = "再開できません: \(error.localizedDescription)"
            return
        }
        player.play()
        paused = false
        updateNowPlaying()
    }

    func togglePause() {
        if paused { resume() } else { pause() }
    }

    /// 少し前に戻って読み直す。一時停止しているときは、戻すだけで止めたままにする。
    @discardableResult
    func rewind() -> Bool {
        guard phase == .speaking else { return false }
        let frames = Double(Self.rewindSeconds) * format.sampleRate * Double(speed)
        let segments = timeline.rewind(by: Int(frames), now: currentFrame)
        guard !segments.isEmpty else { return false }
        // 止めると、積んである音は捨てられ、プレーヤーの時刻は 0 に戻る
        player.stop()
        pausedFrame = 0
        for segment in segments { enqueue(segment.samples, clip: segment.clip) }
        if !paused {
            // イヤホンの抜き差しなどで、エンジンが止まっていることがある
            if !audio.isRunning { try? audio.start() }
            if audio.isRunning { player.play() }
        }
        return true
    }

    /// プレーヤーの時刻（再生を始めてからのフレーム数）。
    private var currentFrame: Int {
        if paused { return pausedFrame }
        guard let node = player.lastRenderTime, let time = player.playerTime(forNodeTime: node) else { return 0 }
        return Int(time.sampleTime)
    }

    private func run(token: Int, signals: AsyncStream<Void>, backend: Backend) async {
        // 合成が終わるまで画面を消さない。合成した分の再生は、画面を閉じても続く
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            player.stop()
            audio.stop()
            // 次の読み上げに替わったときは、状態をそちらに任せる
            if token == generation {
                UIApplication.shared.isIdleTimerDisabled = false
                phase = .idle
                paused = false
                inputOpen = false
                pending = []
                updateNowPlaying()
                Shared.audio.end(.playback)
                if case .chibi = backend { unloadChibiLater() }
            }
        }
        do {
            try Task.checkCancellation()
            // 声の準備より先に始めておく。準備している間に電話が来ても、一時停止したことを覚えておき、終わったら再開できる
            try Shared.audio.begin(.playback)
            if inBackground {
                // 裏にいるアプリは、音を出していないと止められる。声ができるまで、先に無音を鳴らしておく
                try audio.start()
                player.play()
            }
            let sampleRate: Int
            switch backend {
            case .irodori:
                sampleRate = IrodoriV5Audio.sampleRate
            case .chibi(let chibi, _):
                // WebView の中で動くので、前面でないと止まることがある。前面になってからモデルを読む
                sampleRate = try await whenActive(index: 0, doing: "chibi を準備しています") {
                    try await chibi.prepare()
                }
            }
            try Task.checkCancellation()
            player.stop()
            if audio.isRunning { audio.stop() }
            useSampleRate(sampleRate)
            timePitch.rate = speed
            pausedFrame = 0
            // 準備している間に、ロック画面や電話で一時停止していれば、再開されるまで鳴らさない（resume がエンジンも動かす）
            if !paused {
                try audio.start()
                player.play()
            }

            // Irodori で参照音声がなければ、1 つ目のまとまりの声を 2 つ目以降の参照音声にして声をそろえる
            var reference: URL?
            if case .irodori(_, let fixed) = backend { reference = fixed }
            let context = FileManager.default.temporaryDirectory.appendingPathComponent("context.wav")
            defer { try? FileManager.default.removeItem(at: context) }
            timeline.reset()
            var waiter = signals.makeAsyncIterator()
            var index = 0
            var unreadable = 0
            while true {
                try Task.checkCancellation()
                guard let chunk = takeChunk() else {
                    if !inputOpen { break }
                    if timeline.remaining == 0, phase == .speaking { status = "続きを待っています" }
                    _ = await waiter.next()
                    continue
                }
                let samples: [Float]
                switch backend {
                case .irodori(let irodori, _):
                    let result = try await whenActive(index: index) {
                        try await irodori.synthesize(IrodoriV5Request(text: chunk, referenceURL: reference))
                    }
                    if reference == nil {
                        try result.writeWAV(to: context)
                        reference = context
                    }
                    samples = result.samples
                case .chibi(let chibi, let voice):
                    let result = try await whenActive(index: index) {
                        try await chibi.synthesize(chunk, voice: voice)
                    }
                    if result.utterances == 0 { unreadable += 1 }
                    samples = result.samples
                }
                if phase == .loading, !samples.isEmpty { phase = .speaking }
                schedule(samples)
                index += 1
            }
            status = "再生しています"
            // 最後のまとまりの再生が終わるまで待つ（一時停止の間も待つ）
            while timeline.remaining > 0 {
                try await Task.sleep(for: .milliseconds(100))
            }
            status = unreadable > 0 ? "読めない文を \(unreadable) か所飛ばしました（chibi は日本語の文を読みます）" : ""
            // 1 文も鳴らせなかった（読めない文だけ、または記号だけ）
            if phase == .loading, token == generation { failed = true }
        } catch is CancellationError {
            status = "止めました"
        } catch {
            status = "失敗しました: \(error.localizedDescription)"
            if token == generation { failed = true }
        }
    }

    /// キューから 1 回に合成する分を取り出す。短い文は束ね、まだ文が足されるなら短いうちは待つ。
    private func takeChunk(minChars: Int = 40, maxChars: Int = 200) -> String? {
        var chunk = ""
        var count = 0
        for unit in pending {
            if !chunk.isEmpty, chunk.count + unit.count > maxChars { break }
            chunk += unit
            count += 1
            if chunk.count >= minChars { break }
        }
        guard count > 0 else { return nil }
        if chunk.count < minChars, inputOpen, count == pending.count { return nil }
        pending.removeFirst(count)
        return chunk
    }

    /// 前面にあるときだけ work をする。バックグラウンドの間は待ち（合成済みの分の再生は続く）、前面に戻ったら再開する。
    /// Irodori は GPU を、chibi は WebView（WebKit の別プロセス）を使うので、バックグラウンドでは断られたり止められたりする。
    /// ただし、ショートカットから chibi で始めた読み上げ（inBackground）では、裏でも待たずに作る。続けて失敗したら、前面に戻るのを待つ。
    private func whenActive<T>(index: Int, doing: String? = nil, _ work: () async throws -> T) async throws -> T {
        while true {
            try Task.checkCancellation()
            let total = inputOpen ? "" : " / \(index + 1 + pending.count)"
            if !appActive, !(inBackground && backgroundFailures < Self.maxBackgroundFailures) {
                status = "画面を閉じている間は合成を待ちます（\(index)\(total) まで再生できます）"
                try await Task.sleep(for: .milliseconds(300))
                continue
            }
            status = doing ?? "\(index + 1)\(total) を合成しています"
            do {
                let value = try await work()
                backgroundFailures = 0
                return value
            } catch {
                // 合成の途中で画面を閉じたときは、前面に戻ってからやり直す
                if appActive || error is CancellationError { throw error }
                backgroundFailures += 1
            }
        }
    }

    /// プレーヤーをエンジンのサンプリング周波数につなぎ直す。オーディオエンジンが止まっている間に呼ぶ。
    private func useSampleRate(_ rate: Int) {
        guard format.sampleRate != Double(rate),
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1) else { return }
        self.format = format
        audio.connect(player, to: timePitch, format: format)
        audio.connect(timePitch, to: audio.mainMixerNode, format: format)
    }

    private func unloadChibiLater() {
        chibiUnload?.cancel()
        chibiUnload = Task { [weak self] in
            try? await Task.sleep(for: Self.chibiIdle)
            guard !Task.isCancelled, let self, !self.busy else { return }
            self.chibi?.unload()
        }
    }

    private func schedule(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        enqueue(samples[...], clip: timeline.append(samples, now: currentFrame))
    }

    /// 音をプレーヤーに積む。再生し終えたら timeline に知らせる。
    private func enqueue(_ samples: ArraySlice<Float>, clip: Int) {
        let epoch = timeline.epoch
        let keep = Int(Double(Self.keepSeconds) * format.sampleRate)
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            // 積めない音は、鳴らし終えたことにする（終わりを待ち続けないように）
            timeline.finish(clip: clip, epoch: epoch, keep: keep)
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.timeline.finish(clip: clip, epoch: epoch, keep: keep) }
        }
    }

    // MARK: - ロック画面とコントロールセンター

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard busy else {
            center.nowPlayingInfo = nil
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowPlayingTitle.isEmpty ? "読み上げ" : nowPlayingTitle,
            MPMediaItemPropertyArtist: engine.title,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0,
        ]
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        handle(center.playCommand) { speaker in
            guard speaker.paused else { return false }
            speaker.resume()
            return true
        }
        handle(center.pauseCommand) { speaker in
            guard speaker.busy else { return false }
            speaker.pause()
            return true
        }
        handle(center.togglePlayPauseCommand) { speaker in
            guard speaker.busy else { return false }
            speaker.togglePause()
            return true
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.rewindSeconds)]
        handle(center.skipBackwardCommand) { $0.rewind() }
        handle(center.stopCommand) { speaker in
            guard speaker.busy else { return false }
            speaker.stop()
            return true
        }
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (SpeakModel) -> Bool) {
        command.isEnabled = true
        command.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, action(self) else { return .commandFailed }
                return .success
            }
        }
    }
}

struct SpeakError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
