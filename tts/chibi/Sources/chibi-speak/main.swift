// speak の chibi-tts 版。標準入力の文を chibi-tts で音にし、文ごとに再生する（-o なら 1 つの WAV に保存する）。
// chibi-runtime（npm、WebAssembly）を macOS 標準の JavaScriptCore で動かす。常駐はしない（読み込みが速いため）。
//
// 使い方（bin/speak から呼ぶ）:
//   chibi-speak --runtime <chibi-runtime のフォルダー> --models <モデルの置き場所> [--voice 名前] [--speed N]
//               [-o out.wav] [--no-play] < 文
// 再生には LLM_SPEAK_PLAYER（既定 afplay）を使う。
import CryptoKit
import Foundation
import JavaScriptCore
import Security

struct Failure: Error {
    let message: String
    var code: Int32 = 1
}

func log(_ text: String) {
    FileHandle.standardError.write(Data("\(text)\n".utf8))
}

// MARK: - 引数

struct Options {
    var runtime = ""
    var models = ""
    var voice = "mio"
    var speed = 1.0
    var output: String?
    var play = true
}

func parse(_ args: [String]) throws -> Options {
    var options = Options()
    var i = 0
    func value(_ name: String) throws -> String {
        i += 1
        guard i < args.count else { throw Failure(message: "\(name) に値が必要です", code: 2) }
        return args[i]
    }
    while i < args.count {
        switch args[i] {
        case "--runtime": options.runtime = try value("--runtime")
        case "--models": options.models = try value("--models")
        case "--voice": options.voice = try value("--voice")
        case "--speed":
            let text = try value("--speed")
            // chibi-tts が受け付ける速さは 0.25〜4 倍
            guard let speed = Double(text), speed >= 0.25, speed <= 4 else {
                throw Failure(message: "chibi の --speed は 0.25〜4 の数で指定してください: \(text)", code: 2)
            }
            options.speed = speed
        case "-o": options.output = try value("-o")
        case "--no-play": options.play = false
        default: throw Failure(message: "不明な引数: \(args[i])", code: 2)
        }
        i += 1
    }
    if options.runtime.isEmpty || options.models.isEmpty {
        throw Failure(message: "--runtime と --models が必要です", code: 2)
    }
    return options
}

// MARK: - モデルの取得

struct ModelFile {
    let name: String
    let file: String
    let url: String
    let size: Int
    let sha256: String
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func download(_ url: URL) throws -> Data {
    let done = DispatchSemaphore(value: 0)
    var result: Result<Data, Error> = .failure(Failure(message: "取得できませんでした"))
    let task = URLSession.shared.dataTask(with: url) { data, response, error in
        if let error {
            result = .failure(error)
        } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            result = .failure(Failure(message: "HTTP \(status)"))
        } else {
            result = .success(data ?? Data())
        }
        done.signal()
    }
    task.resume()
    done.wait()
    return try result.get()
}

/// 置き場所にあるファイルを、大きさと SHA-256 を確かめて返す。なければ（合わなければ）取ってきて置く。
/// chibi-runtime がブラウザーでするのと同じく、読むたびに確かめる。
func ensure(_ model: ModelFile, in dir: URL) throws -> URL {
    let path = dir.appendingPathComponent(model.file)
    if let data = try? Data(contentsOf: path), data.count == model.size, sha256(data) == model.sha256 {
        return path
    }
    log("chibi: \(model.file) を取得しています（\(String(format: "%.1f", Double(model.size) / 1_000_000)) MB）")
    guard let url = URL(string: model.url) else { throw Failure(message: "\(model.name) の URL がありません") }
    let data: Data
    do {
        data = try download(url)
    } catch {
        throw Failure(message: "\(model.file) を取得できません（初めてはネットにつながっている必要があります）: \(error.localizedDescription)")
    }
    guard data.count == model.size, sha256(data) == model.sha256 else {
        throw Failure(message: "\(model.file) の大きさか SHA-256 が chibi-runtime のカタログと違います")
    }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try data.write(to: path, options: .atomic)
    return path
}

// MARK: - JavaScriptCore

final class Chibi {
    let context: JSContext
    var thrown: JSValue?

    init() {
        context = JSContext()!
        context.exceptionHandler = { [unowned self] _, exception in self.thrown = exception }
        let readText: @convention(block) (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
        let readBytes: @convention(block) (String) -> JSValue? = { path in
            guard let current = JSContext.current(), let data = FileManager.default.contents(atPath: path) else { return nil }
            return makeBytes(data, in: current)
        }
        let write: @convention(block) (String) -> Void = { log($0) }
        context.setObject(readText, forKeyedSubscript: "__readText" as NSString)
        context.setObject(readBytes, forKeyedSubscript: "__readBytes" as NSString)
        context.setObject(write, forKeyedSubscript: "__log" as NSString)
        context.evaluateScript(prelude)
    }

    /// chibi.<method>(...) を呼ぶ。JavaScript の例外は Failure にする。
    func call(_ method: String, _ args: [Any]) throws -> JSValue {
        thrown = nil
        let chibi = context.objectForKeyedSubscript("chibi")!
        let result = chibi.invokeMethod(method, withArguments: args)
        if let thrown {
            let message = thrown.objectForKeyedSubscript("message")?.toString() ?? thrown.toString() ?? "?"
            throw Failure(message: "chibi: \(message)")
        }
        guard let result else { throw Failure(message: "chibi: \(method) が値を返しませんでした") }
        return result
    }

    func floats(_ value: JSValue) -> [Float] {
        let ref = context.jsGlobalContextRef
        guard let object = JSValueToObject(ref, value.jsValueRef, nil),
              JSValueGetTypedArrayType(ref, value.jsValueRef, nil) == kJSTypedArrayTypeFloat32Array,
              let bytes = JSObjectGetTypedArrayBytesPtr(ref, object, nil) else { return [] }
        let count = JSObjectGetTypedArrayLength(ref, object, nil)
        return Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: Float.self), count: count))
    }
}

func makeBytes(_ data: Data, in context: JSContext) -> JSValue? {
    let ref = context.jsGlobalContextRef
    guard let object = JSObjectMakeTypedArray(ref, kJSTypedArrayTypeUint8Array, data.count, nil) else { return nil }
    if !data.isEmpty, let bytes = JSObjectGetTypedArrayBytesPtr(ref, object, nil) {
        data.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: data.count)
    }
    return JSValue(jsValueRef: object, in: context)
}

/// JIT を使えるか（allow-jit を付けて署名したか）。使えないと WebAssembly はインタプリタで動き、30 倍ほど遅い。
func canUseJIT() -> Bool {
    guard let task = SecTaskCreateFromSelf(nil) else { return false }
    let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.cs.allow-jit" as CFString, nil)
    return (value as? Bool) == true
}

// MARK: - WAV と再生

func wav(_ samples: [Float], sampleRate: Int) -> Data {
    var data = Data()
    func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    let bytes = samples.count * 2
    data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + bytes))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(sampleRate)); put(UInt32(sampleRate * 2)); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(UInt32(bytes))
    data.reserveCapacity(data.count + bytes)
    for sample in samples {
        put(Int16(max(-1, min(1, sample)) * 32767))
    }
    return data
}

final class Player {
    let command: String
    let dir: URL
    var sampleRate = 24000
    private var process: Process?
    private var file: URL?
    private var count = 0

    init(command: String, dir: URL) {
        self.command = command
        self.dir = dir
    }

    var busy: Bool { process?.isRunning ?? false }

    /// 前の音が鳴り終わるのを待ってから、次の音を鳴らし始める（鳴り終わるのは待たない）。
    func start(_ samples: [Float]) throws {
        wait()
        count += 1
        let path = dir.appendingPathComponent("\(count).wav")
        try wav(samples, sampleRate: sampleRate).write(to: path)
        // LLM_SPEAK_PLAYER は引数を含められる（speak_client.py の shlex.split と同じく、シェルに分けさせる）
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "\(command) \"$1\"", "sh", path.path]
        try process.run()
        self.process = process
        file = path
    }

    func wait() {
        process?.waitUntilExit()
        process = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
    }
}

// MARK: - 本体

func run() throws {
    let options = try parse(Array(CommandLine.arguments.dropFirst()))
    let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Failure(message: "テキストが空です", code: 2)
    }
    if !canUseJIT() {
        log("chibi: JIT を使えないので遅くなります。allow-jit を付けて署名し直してください（README の「chibi で読み上げる」）")
    }

    let runtime = URL(fileURLWithPath: options.runtime).standardizedFileURL.path
    let models = URL(fileURLWithPath: (options.models as NSString).expandingTildeInPath)
    let chibi = Chibi()
    let files = try chibi.call("files", [runtime]).toArray() as? [[String: Any]] ?? []
    let wanted = files.compactMap { entry -> ModelFile? in
        guard let name = entry["name"] as? String, let file = entry["file"] as? String, let url = entry["url"] as? String,
              let size = entry["size"] as? Int, let sha = entry["sha256"] as? String else { return nil }
        return ModelFile(name: name, file: file, url: url, size: size, sha256: sha)
    }
    guard wanted.count == 3 else { throw Failure(message: "chibi-runtime のカタログを読めません") }
    let paths = try wanted.map { try ensure($0, in: models).path }

    let opened = try chibi.call("open", [runtime] + paths)
    let voices = opened.objectForKeyedSubscript("voices").toArray() as? [String] ?? []
    let sampleRate = Int(opened.objectForKeyedSubscript("sampleRate").toInt32())
    guard voices.contains(options.voice) else {
        throw Failure(message: "chibi に声 \(options.voice) はありません（\(voices.joined(separator: "、")) から選ぶ）", code: 2)
    }

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chibi-speak-\(getpid())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let player = Player(command: ProcessInfo.processInfo.environment["LLM_SPEAK_PLAYER"].flatMap { $0.isEmpty ? nil : $0 } ?? "afplay",
                        dir: dir)
    player.sampleRate = sampleRate

    // Ctrl-C では、鳴らしている音を止め、一時ファイルを消して終わる
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    var sources: [DispatchSourceSignal] = []
    for number in [SIGINT, SIGTERM] {
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler {
            player.stop()
            try? FileManager.default.removeItem(at: dir)
            exit(130)
        }
        source.resume()
        sources.append(source)
    }

    // 1 文目はできたらすぐ鳴らす。鳴っている間にできた文はためておき、鳴り終わったらまとめて鳴らす
    // （短い文を 1 つずつ鳴らすと、再生コマンドを起動するたびに間が空くため）
    var pending: [Float] = []
    var all: [Float] = []
    var spoken = false
    for sentence in try chibi.call("sentences", [text]).toArray() as? [String] ?? [] {
        let samples = chibi.floats(try chibi.call("synthesize", [sentence, options.voice, options.speed]))
        if samples.isEmpty { continue }
        spoken = true
        if options.output != nil { all += samples }
        guard options.play else { continue }
        pending += samples
        if !player.busy {
            try player.start(pending)
            pending = []
        }
    }
    if options.play {
        if !pending.isEmpty { try player.start(pending) }
        player.wait()
    }
    if !spoken {
        throw Failure(message: "chibi は日本語の文しか読めません")
    }

    if let output = options.output {
        let url = URL(fileURLWithPath: output)
        try wav(all, sampleRate: sampleRate).write(to: url, options: .atomic)
        log("speak: 保存しました: \(url.path)")
    }
    _ = sources
}

do {
    try run()
} catch let failure as Failure {
    log("speak: \(failure.message)")
    exit(failure.code)
} catch {
    log("speak: \(error.localizedDescription)")
    exit(1)
}
