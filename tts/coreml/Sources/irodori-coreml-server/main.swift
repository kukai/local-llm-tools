// speak の読み上げサーバー。Irodori-TTS v5-Small-MF の Core ML 移植を使う。
//
// Unix ソケットで 1 行の JSON（text / speed / ref_wav）を受け取り、まとまりごとに WAV を
// 作って {"wav": パス} を 1 行ずつ返し、最後に {"done": true} を返す。クライアントが
// 1 つ目を再生している間に次のまとまりを作る。
//
// - 速さはモデルの長さ予測では変えられないので、生成した音声を AVAudioUnitTimePitch で
//   縮める（音程は変わらない）
// - 前の音声に続けて生成する機能（continuation）がないので、参照音声が指定されていなければ、
//   1 つ目のまとまりの音声を参照音声にして 2 つ目以降の声をそろえる
import AVFoundation
import Darwin
import Foundation
import IrodoriTTSV5

// MARK: - 設定

struct Options {
    var socketPath = ""
    var modelDirectory = ""
    var idleMinutes = 10.0
    var speed: Float = 1.25
    var seed: UInt32 = 0
    var referencePath = ""

    static func parse(_ args: [String]) -> Options {
        var options = Options()
        var i = 1
        func value() -> String {
            i += 1
            guard i < args.count else { fail("\(args[i - 1]) に値が必要です") }
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--socket": options.socketPath = value()
            case "--model-dir": options.modelDirectory = value()
            case "--idle-min": options.idleMinutes = Double(value()) ?? 10
            case "--speed": options.speed = Float(value()) ?? 1.25
            case "--seed": options.seed = UInt32(value()) ?? 0
            case "--ref-wav": options.referencePath = value()
            default: fail("不明なオプション: \(args[i])")
            }
            i += 1
        }
        guard !options.socketPath.isEmpty, !options.modelDirectory.isEmpty else {
            fail("--socket と --model-dir が必要です")
        }
        return options
    }
}

let idleCheckSeconds: Int32 = 30
// 1 回に生成する文字数の目安
let chunkMinChars = 40
let chunkMaxChars = 200

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    FileHandle.standardError.write("[\(formatter.string(from: Date()))] \(message)\n".data(using: .utf8)!)
}

func fail(_ message: String) -> Never {
    log("error: \(message)")
    exit(2)
}

// MARK: - 文の区切り

/// 改行で終わる行に句読点がなければ「。」を足す。groupChunks が文をそのままつなぐので、足さないと
/// 見出しや箇条書きが次の行とくっつく（「Mac」「Xcode」が「MacXcode」になる）。記号だけの行には足さない。
func endLine(_ line: String) -> String {
    let line = line.trimmingCharacters(in: .whitespaces)
    guard let last = line.last, !"。．！？!?…、，,：:；;".contains(last),
          line.contains(where: { $0.isLetter || $0.isNumber }) else { return line }
    return (last == "." ? String(line.dropLast()) : line) + "。"
}

/// 文末の記号（全角・半角）と改行で区切る。記号は前の文に残す。
func splitSentences(_ text: String) -> [String] {
    var sentences: [String] = []
    var current = ""
    for ch in text {
        if ch.isNewline {
            sentences.append(endLine(current))
            current = ""
            continue
        }
        current.append(ch)
        if "。．！？!?".contains(ch) {
            sentences.append(current)
            current = ""
        }
    }
    sentences.append(current)
    return sentences.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// 短い文を minChars 以上のまとまりに束ねる。最後の短い残りは 1 つ前に入れる。
func groupChunks(_ sentences: [String], minChars: Int = chunkMinChars,
                 maxChars: Int = chunkMaxChars) -> [String] {
    var chunks: [String] = []
    var current = ""
    for sentence in sentences {
        if !current.isEmpty, current.count + sentence.count > maxChars {
            chunks.append(current)
            current = ""
        }
        current += sentence
        if current.count >= minChars {
            chunks.append(current)
            current = ""
        }
    }
    if !current.isEmpty {
        if let last = chunks.last, last.count + current.count <= maxChars {
            chunks[chunks.count - 1] = last + current
        } else {
            chunks.append(current)
        }
    }
    return chunks
}

// MARK: - 音声

let sampleRate = Double(IrodoriV5Audio.sampleRate)

/// 音程を変えずに再生速度を rate 倍にする（1.25 なら長さが 0.8 倍）。
func timeStretch(_ samples: [Float], rate: Float) throws -> [Float] {
    if abs(rate - 1) < 0.001 || samples.isEmpty { return samples }
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let pitch = AVAudioUnitTimePitch()
    pitch.rate = rate
    engine.attach(player)
    engine.attach(pitch)
    engine.connect(player, to: pitch, format: format)
    engine.connect(pitch, to: engine.mainMixerNode, format: format)
    let blockFrames: AVAudioFrameCount = 4096
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: blockFrames)
    try engine.start()
    defer { engine.stop() }

    let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
    input.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { src in
        input.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
    }
    player.scheduleBuffer(input, completionHandler: nil)
    player.play()

    // 縮めた後の長さに、TimePitch の遅れの分を少し足して書き出す
    let expected = Int(Double(samples.count) / Double(rate)) + Int(sampleRate * 0.1)
    let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: blockFrames)!
    var result: [Float] = []
    result.reserveCapacity(expected)
    var stalled = 0  // 書き出せなかった回数。続くときは止める（無限ループにしない）
    while result.count < expected {
        let frames = AVAudioFrameCount(min(Int(blockFrames), expected - result.count))
        switch try engine.renderOffline(frames, to: output) {
        case .success:
            stalled = 0
            let channel = output.floatChannelData![0]
            result.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
            stalled += 1
            if stalled > 100 {
                throw NSError(domain: "speak", code: 1, userInfo: [NSLocalizedDescriptionKey: "速さの変換が進みません"])
            }
            continue
        case .error:
            throw NSError(domain: "speak", code: 1, userInfo: [NSLocalizedDescriptionKey: "速さの変換に失敗しました"])
        @unknown default:
            throw NSError(domain: "speak", code: 1, userInfo: [NSLocalizedDescriptionKey: "速さの変換に失敗しました"])
        }
    }
    return result
}

/// 16 bit PCM・モノラルの WAV を書く。
func writeWAV(_ samples: [Float], to url: URL) throws {
    var data = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let rate = UInt32(sampleRate)
    let byteCount = UInt32(samples.count * 2)
    data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
    append(UInt16(1)); append(UInt16(1)); append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); append(byteCount)
    for sample in samples {
        // NaN や無限大は Int16 に変換すると落ちるので 0 にする
        let value = sample.isFinite ? max(-1, min(1, sample)) : 0
        append(Int16(value * 32767))
    }
    try data.write(to: url)
}

// MARK: - ソケット

/// 1 本の接続。1 行ずつ読み書きする。
final class Connection {
    let fd: Int32
    private var buffer = Data()

    init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    func readLine() -> String? {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                return String(data: line, encoding: .utf8)
            }
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { return buffer.isEmpty ? nil : String(data: buffer, encoding: .utf8) }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }

    /// 送れなければ false（クライアントが中断した）。
    @discardableResult
    func send(_ payload: [String: Any]) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        data.append(UInt8(ascii: "\n"))
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
}

func listenSocket(at path: String) -> Int32 {
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { fail("ソケットを作れません") }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard path.utf8.count < capacity else { fail("ソケットのパスが長すぎます: \(path)") }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bound == 0 else { fail("ソケットを開けません: \(path)") }
    chmod(path, 0o600)
    guard listen(fd, 4) == 0 else { fail("ソケットで待てません") }
    return fd
}

// MARK: - 読み上げ

/// 1 つのリクエストに答える。
func handle(_ conn: Connection, engine: IrodoriV5Engine, outDir: URL, options: Options) async {
    guard let line = conn.readLine(), !line.isEmpty,
          let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
          let text = request["text"] as? String
    else {
        conn.send(["error": "リクエストを読めません"])
        return
    }
    let speed = Float((request["speed"] as? Double) ?? Double(options.speed))
    guard speed > 0 else {
        conn.send(["error": "速さは 0 より大きい値にしてください: \(speed)"])
        return
    }
    var reference: URL? = nil
    if let path = request["ref_wav"] as? String, !path.isEmpty {
        reference = URL(fileURLWithPath: path)
    } else if !options.referencePath.isEmpty {
        reference = URL(fileURLWithPath: (options.referencePath as NSString).expandingTildeInPath)
    }

    let chunks = groupChunks(splitSentences(text))
    if chunks.isEmpty {
        conn.send(["done": true])
        return
    }
    let context = outDir.appendingPathComponent("context.wav")
    let started = Date()
    for (index, chunk) in chunks.enumerated() {
        let t = Date()
        let audio: IrodoriV5Result
        do {
            audio = try await engine.synthesize(
                IrodoriV5Request(text: chunk, seed: options.seed, referenceURL: reference))
        } catch {
            conn.send(["error": "生成に失敗しました: \(error.localizedDescription)"])
            return
        }
        let wav = outDir.appendingPathComponent("\(getpid())-\(UInt64(Date().timeIntervalSince1970 * 1e9)).wav")
        do {
            try writeWAV(try timeStretch(audio.samples, rate: speed), to: wav)
            if reference == nil {
                // 参照音声がなければ、1 つ目のまとまりの声を 2 つ目以降の参照音声にする
                try writeWAV(audio.samples, to: context)
                reference = context
            }
        } catch {
            conn.send(["error": "音声を書き出せません: \(error.localizedDescription)"])
            return
        }
        log(String(format: "chunk %d/%d: %.2fs for %.2fs audio (before speed)",
                   index + 1, chunks.count, Date().timeIntervalSince(t), audio.metrics.audioSeconds))
        if !conn.send(["wav": wav.path]) {
            try? FileManager.default.removeItem(at: wav)
            log("client disconnected")
            return
        }
    }
    try? FileManager.default.removeItem(at: context)
    conn.send(["done": true])
    log(String(format: "request done: %d chunks in %.2fs", chunks.count, Date().timeIntervalSince(started)))
    return
}

// MARK: - main

signal(SIGPIPE, SIG_IGN)  // クライアントが途中で切っても落ちない
let options = Options.parse(CommandLine.arguments)
let outDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("speak-coreml-\(getpid())", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func cleanup() {
    unlink(options.socketPath)
    try? FileManager.default.removeItem(at: outDir)
}

// kill（SIGTERM）で止めたときも、ソケットと一時ファイルを片付けてから終わる
signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
termSource.setEventHandler {
    cleanup()
    exit(0)
}
termSource.resume()

let loadStarted = Date()
let store = IrodoriV5ModelStore(directory: URL(fileURLWithPath: options.modelDirectory, isDirectory: true))
let model: IrodoriV5InstalledModel
do {
    // 入っていなければ Hugging Face から取得する（INT8、約 1.5 GB）
    model = try await store.install(.int8)
} catch {
    cleanup()
    fail("モデルを用意できません: \(error.localizedDescription)")
}
let engine = IrodoriV5Engine(modelDirectory: model.directory)
// 最初の読み上げで待たないよう、1 つ目のまとまりと同じ流れ（40 文字以上・参照音声なし）で
// 一度準備しておく。Core ML のモデルは、生成する長さの区分や参照音声の有無ごとに別で、
// 初めて使うときに数秒かかる。すべてを準備すると起動が 10 秒ほど延びるわりに、
// 読み込み直後の 1 回目の間が 1 秒ほど縮むだけだったので、1 つ目の分だけにしている
_ = try? await engine.preload(IrodoriV5Request(
    text: "読み上げの準備をしています。少しだけお待ちください。準備が終わったら読み上げます。",
    seed: options.seed))
log(String(format: "model coreml loaded in %.1fs (%@)", Date().timeIntervalSince(loadStarted), model.directory.path))

let server = listenSocket(at: options.socketPath)
log("listening on \(options.socketPath) (idle timeout \(options.idleMinutes) min)")
// 使われなかった時間は実時間で数える（Mac のスリープを挟んでも遅れないように）
var lastUsed = Date()
while true {
    var pfd = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
    let ready = poll(&pfd, 1, idleCheckSeconds * 1000)
    if ready <= 0 {
        if Date().timeIntervalSince(lastUsed) >= options.idleMinutes * 60 {
            log("idle timeout, exiting to release the model")
            break
        }
        continue
    }
    let client = accept(server, nil, nil)
    if client < 0 { continue }
    await handle(Connection(fd: client), engine: engine, outDir: outDir, options: options)
    lastUsed = Date()
}
close(server)
cleanup()
