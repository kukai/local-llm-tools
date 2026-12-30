// 音声を文字起こしし、確定した文から順に標準出力へ出す。
//
//   listen-transcriber --locale ja-JP <音声ファイル>...
//   listen-transcriber --locale ja-JP --mic [--silence 秒] [--max-seconds 秒]
//
// ファイル: 複数のファイルは、空行をはさんで順に出す。
// マイク: 次のどれかで止める。止めたら、それまでに聞いた分を確定させて出す。
//   - 話したあと --silence 秒（既定 3、0 なら使わない）新しい言葉がない
//   - --max-seconds 秒（0 なら上限なし）たった
//   - 端末で Enter を押した（/dev/tty から読む。パイプの途中でも使える）
//   - Ctrl-C（SIGINT）か SIGTERM を受けた
//   聞き取り中の文字は、標準エラーが端末のときだけ途中経過として出す。
//   標準出力も端末のときは、確定した区切りごとに改行する（途中経過を消す \r が、改行のない確定文まで
//   消さないように）。パイプやファイルには、ファイルのときと同じく改行なしでつなげて出す。
//   そのときも標準エラーが端末なら、確定した文を標準エラーにも出して画面に残す。
//   確かめるときは、環境変数 LISTEN_TEST_AUDIO に音声ファイルを渡すと、マイクの代わりにそれを実時間で流す。
// 最後に改行を付ける。標準出力には文字起こしの結果だけを出し、進み具合やエラーは標準エラーへ出す。
// 終了コード: 0 成功、1 実行時のエラー（読めない音声、マイクを使えないなど）、2 使い方の誤り
import AVFoundation
import Foundation
import Speech

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write("listen: \(message)\n".data(using: .utf8)!)
    exit(code)
}

/// 標準出力に最後に書いた文字が改行か（最後の改行を重ねないため）。
nonisolated(unsafe) var outputEndsWithNewline = false

func writeOut(_ text: String) {
    guard !text.isEmpty else { return }
    FileHandle.standardOutput.write(text.data(using: .utf8)!)
    outputEndsWithNewline = text.hasSuffix("\n")
}

struct Options {
    var locale = "ja-JP"
    var files: [String] = []
    var mic = false
    var silence = 3.0
    var maxSeconds = 0.0
}

func parseArguments() -> Options {
    var options = Options()
    var args = CommandLine.arguments.dropFirst()
    func seconds(_ name: String) -> Double {
        guard let value = args.popFirst(), let number = Double(value), number >= 0 else {
            fail("秒数は 0 以上の数で指定してください（\(name)）", code: 2)
        }
        return number
    }
    while let arg = args.popFirst() {
        switch arg {
        case "--locale":
            guard let value = args.popFirst() else { fail("--locale に言語が必要です", code: 2) }
            options.locale = value
        case "--mic": options.mic = true
        case "--silence": options.silence = seconds("--silence")
        case "--max-seconds": options.maxSeconds = seconds("-t")
        case "--":
            options.files += args
            args = []
        default:
            if arg.hasPrefix("-") { fail("不明なオプション: \(arg)", code: 2) }
            options.files.append(arg)
        }
    }
    if options.mic == !options.files.isEmpty {
        fail("音声ファイルか --mic のどちらか一方を指定してください", code: 2)
    }
    return options
}

/// 言語のモデルが端末になければ取得する（初回だけ時間がかかる）。
func prepareModel(for transcriber: SpeechTranscriber) async throws {
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
        FileHandle.standardError.write("listen: 文字起こしのモデルを取得しています…\n".data(using: .utf8)!)
        try await request.downloadAndInstall()
    }
}

// MARK: - ファイル

func transcribe(_ path: String, locale: Locale) async throws {
    let file: AVAudioFile
    do {
        file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    } catch {
        fail("音声として読めません: \(path)", code: 1)
    }
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                        reportingOptions: [], attributeOptions: [])
    try await prepareModel(for: transcriber)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    // 確定した結果（volatile でないもの）だけが届く。届いた順にすぐ出す
    let printer = Task {
        for try await result in transcriber.results {
            writeOut(String(result.text.characters))
        }
    }
    if let last = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: last)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    try await printer.value
}

// MARK: - マイク

/// 聞き取り中の文字を、標準エラーの 1 行に上書きで出す（標準エラーが端末のときだけ）。
/// 確定した文の書き出しもここを通し、同じ端末の行を途中経過で消さないようにする。
final class Preview: @unchecked Sendable {
    private let enabled = isatty(STDERR_FILENO) == 1
    /// 標準出力も端末なら、確定した文は途中経過と同じ画面に出る
    private let sharesTerminal = isatty(STDERR_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    private let lock = NSLock()

    /// 確定した文を標準出力に出す。同じ端末なら、途中経過を消してから書き、改行で行を終える。
    /// 標準出力がパイプやファイルで、標準エラーだけが端末なら、画面に残すために標準エラーにも書く
    /// （書かないと、画面には途中経過しか出ず、止めたときにそれも消える）。
    func commit(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        if enabled {
            FileHandle.standardError.write("\r\u{1B}[K".data(using: .utf8)!)
            if !sharesTerminal && !text.isEmpty {
                FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
            }
        }
        writeOut(sharesTerminal && !text.isEmpty ? text + "\n" : text)
    }

    func show(_ text: String) {
        guard enabled else { return }
        // 長いと折り返して上書きできなくなるので、末尾だけ見せる
        let tail = text.count > 30 ? "…" + String(text.suffix(30)) : text
        write("\r\u{1B}[K\u{1B}[2m\(tail)\u{1B}[0m")
    }

    func clear() {
        guard enabled else { return }
        write("\r\u{1B}[K")
    }

    func message(_ text: String) {
        clear()
        FileHandle.standardError.write("listen: \(text)\n".data(using: .utf8)!)
    }

    private func write(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        FileHandle.standardError.write(text.data(using: .utf8)!)
    }
}

/// 止める合図をまとめる。最初の 1 回だけ効く。
final class StopSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Never>?
    private var reason: String?

    func stop(_ why: String) {
        lock.lock()
        defer { lock.unlock() }
        guard reason == nil else { return }
        reason = why
        continuation?.resume(returning: why)
        continuation = nil
    }

    func wait() async -> String {
        await withCheckedContinuation { cont in
            lock.lock()
            defer { lock.unlock() }
            if let reason { cont.resume(returning: reason) } else { continuation = cont }
        }
    }
}

/// 最後に言葉が届いた時刻。黙った長さを測るのに使う。
final class LastHeard: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Date?

    func touch() {
        lock.lock()
        time = Date()
        lock.unlock()
    }

    var silentFor: TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return time.map { Date().timeIntervalSince($0) }
    }
}

func requestMicrophone() async {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
        return
    case .notDetermined:
        if await AVCaptureDevice.requestAccess(for: .audio) { return }
    default:
        break
    }
    fail("マイクを使えません。システム設定 → プライバシーとセキュリティ → マイク で、"
         + "このターミナルのアプリを許可してください", code: 1)
}

/// 端末のエコーを止める。Enter や ^C のエコーで行が送られると、途中経過の行が消えずに残るため。
/// 戻す関数を返す（端末でなければ何もしない）。
func silenceEcho() -> () -> Void {
    let fd = open("/dev/tty", O_RDWR)
    guard fd >= 0 else { return {} }
    var saved = termios()
    guard tcgetattr(fd, &saved) == 0 else { close(fd); return {} }
    var quiet = saved
    quiet.c_lflag &= ~tcflag_t(ECHO)
    tcsetattr(fd, TCSANOW, &quiet)
    return {
        tcsetattr(fd, TCSANOW, &saved)
        close(fd)
    }
}

/// 確かめる用: 音声ファイルを、マイクの代わりに実時間で流す（LISTEN_TEST_AUDIO）。流し終えたら黙ったままにする。
func feedTestAudio(_ path: String, to feeder: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
        fail("確かめる用の音声を変換できません: \(path)", code: 1)
    }
    let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
    Thread.detachNewThread {
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
                  (try? file.read(into: buffer, frameCount: chunk)) != nil, buffer.frameLength > 0 else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / file.processingFormat.sampleRate) + 1
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var consumed = false
            converter.convert(to: out, error: nil) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            feeder.yield(AnalyzerInput(buffer: out))
            Thread.sleep(forTimeInterval: Double(buffer.frameLength) / file.processingFormat.sampleRate)
        }
    }
}

func startMicrophone(_ engine: AVAudioEngine, format: AVAudioFormat,
                     feeder: AsyncStream<AnalyzerInput>.Continuation,
                     analyzer: SpeechAnalyzer, inputs: AsyncStream<AnalyzerInput>) async throws {
    let input = engine.inputNode
    let micFormat = input.outputFormat(forBus: 0)
    guard micFormat.sampleRate > 0, let converter = AVAudioConverter(from: micFormat, to: format) else {
        fail("マイクの音声を読めません（入力の機器を確かめてください）", code: 1)
    }
    input.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
        let ratio = format.sampleRate / micFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var consumed = false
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
        if error == nil, out.frameLength > 0 {
            feeder.yield(AnalyzerInput(buffer: out))
        }
    }
    try await analyzer.start(inputSequence: inputs)
    engine.prepare()
    try engine.start()
}

func listenMicrophone(locale: Locale, options: Options) async throws {
    let testAudio = ProcessInfo.processInfo.environment["LISTEN_TEST_AUDIO"].flatMap { $0.isEmpty ? nil : $0 }
    if testAudio == nil { await requestMicrophone() }
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                        reportingOptions: [.volatileResults], attributeOptions: [])
    try await prepareModel(for: transcriber)
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
        fail("文字起こしに使える音声の形式がありません", code: 1)
    }

    let preview = Preview()
    let stop = StopSignal()
    let lastHeard = LastHeard()

    let printer = Task {
        for try await result in transcriber.results {
            let text = String(result.text.characters)
            lastHeard.touch()
            if result.isFinal {
                preview.commit(text)
            } else {
                preview.show(text)
            }
        }
    }

    // マイクの音を、文字起こしの形式に変えて渡す
    let (inputs, feeder) = AsyncStream<AnalyzerInput>.makeStream()
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let engine = AVAudioEngine()
    if let testAudio {
        try await analyzer.start(inputSequence: inputs)
        try feedTestAudio(testAudio, to: feeder, format: format)
    } else {
        try await startMicrophone(engine, format: format, feeder: feeder, analyzer: analyzer, inputs: inputs)
    }
    let restoreEcho = silenceEcho()
    defer { restoreEcho() }

    // 止める合図: Ctrl-C / SIGTERM
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let signalSources = [SIGINT, SIGTERM].map { sig -> DispatchSourceSignal in
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        source.setEventHandler { stop.stop("signal") }
        source.resume()
        return source
    }
    // 止める合図: 端末で Enter（パイプの途中でも /dev/tty から読める）
    var hint = "話してください。"
    if let tty = FileHandle(forReadingAtPath: "/dev/tty") {
        hint += "Enter で終わります"
        Thread.detachNewThread {
            _ = tty.availableData
            stop.stop("enter")
        }
    } else {
        hint += "Ctrl-C で終わります"
    }
    if options.silence > 0 { hint += "（話したあと \(Int(options.silence)) 秒黙っても終わります）" }
    preview.message(hint)
    // 止める合図: 黙った長さ、聞いた時間の上限
    let started = Date()
    let watcher = Task {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            if options.silence > 0, let silent = lastHeard.silentFor, silent >= options.silence {
                stop.stop("silence")
            }
            if options.maxSeconds > 0, Date().timeIntervalSince(started) >= options.maxSeconds {
                stop.stop("time")
            }
        }
    }

    _ = await stop.wait()
    watcher.cancel()
    if testAudio == nil {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
    feeder.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    try await printer.value
    preview.clear()
    signalSources.forEach { $0.cancel() }
}

// MARK: - main

let options = parseArguments()
guard SpeechTranscriber.isAvailable else {
    fail("この Mac では文字起こし（SpeechTranscriber）を使えません", code: 1)
}
guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: options.locale)) else {
    fail("文字起こしできない言語です: \(options.locale)", code: 2)
}
do {
    if options.mic {
        try await listenMicrophone(locale: locale, options: options)
    } else {
        for (index, path) in options.files.enumerated() {
            if index > 0 { writeOut("\n\n") }
            try await transcribe(path, locale: locale)
        }
    }
    if !outputEndsWithNewline { writeOut("\n") }
} catch {
    fail("文字起こしに失敗しました: \(error.localizedDescription)", code: 1)
}
// Enter を待つスレッドが残っていても終わる
exit(0)
