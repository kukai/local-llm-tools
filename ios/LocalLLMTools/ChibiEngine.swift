import Foundation
import WebKit

/// chibi-tts（chibi-runtime の WebAssembly）を、画面に出さない WKWebView の中で動かす。
/// iOS では、アプリの中の JavaScriptCore（JSContext）は JIT を使えず WebAssembly も動かない。
/// WKWebView なら、JIT を使える WebKit の別プロセスで動く。
/// 音は WebView では鳴らさず、サンプルを受け取ってアプリ側（SpeakModel）で鳴らす。
@MainActor
final class ChibiEngine: NSObject {
    struct Audio {
        let samples: [Float]
        /// 音にした発話の数。0 なら、読めない文だけだった
        let utterances: Int
    }

    static let scheme = "chibi"
    static let voices = ["mio", "yamato"]
    static let defaultVoice = "yamato"
    static let modelFiles = ["chibi-tts-int4.gguf", "chibi-yomi-int4.gguf", "words.tsv"]

    /// アプリに同梱した Chibi.bundle（index.html、chibi.mjs、chibi-runtime、models/）
    static var bundled: URL? { Bundle.main.url(forResource: "Chibi", withExtension: "bundle") }

    /// 同梱のファイルがそろっていなければ、その理由。
    static func missingReason(root: URL?) -> String? {
        guard let root else { return "chibi のファイルがアプリに入っていません" }
        func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: root.appending(path: path).path)
        }
        // chibi-runtime は取得スクリプトがそろえてから置くので、1 つあれば全部ある
        var scripts: [String] = []
        if !exists("vendor/chibi-runtime/js/tts.mjs") { scripts.append("scripts/fetch-chibi-runtime.sh ios") }
        if !modelFiles.allSatisfy({ exists("models/\($0)") }) { scripts.append("ios/fetch-chibi-models.sh") }
        guard !scripts.isEmpty else { return nil }
        return "chibi のファイルがアプリに入っていません（リポジトリの直下で \(scripts.joined(separator: " と ")) を実行してから、ビルドし直してください）"
    }

    private let root: URL
    private var webView: WKWebView?
    private var opening: Task<WKWebView, Error>?
    private var navigation: CheckedContinuation<Void, Error>?
    /// モデルを読み込み済みなら、そのサンプリング周波数
    private var sampleRate: Int?

    init(root: URL) {
        self.root = root
    }

    /// モデルを読み込み、音のサンプリング周波数を返す（読み込み済みならそのまま返す）。
    func prepare() async throws -> Int {
        if let sampleRate { return sampleRate }
        let webView = try await page()
        let value = try await run(webView, """
            await window.chibiLoaded;
            if (!window.chibi) throw new Error(`chibi の JS を読み込めません: ${window.chibiLoadError ?? "理由は不明"}`);
            return await window.chibi.prepare();
            """)
        guard let rate = (value as? NSNumber)?.intValue else { throw ChibiError("chibi の準備の結果を読めません") }
        sampleRate = rate
        return rate
    }

    /// 文章を音にする。
    func synthesize(_ text: String, voice: String) async throws -> Audio {
        _ = try await prepare()
        guard let webView else { throw ChibiError("chibi の WebView が閉じられました") }
        let value = try await run(webView, "return await window.chibi.synthesize(text, voice);",
                                  arguments: ["text": text, "voice": voice])
        guard let dict = value as? [String: Any],
              let encoded = dict["audio"] as? String,
              let data = Data(base64Encoded: encoded)
        else { throw ChibiError("chibi の音を読めません") }
        let samples = [Float](unsafeUninitializedCapacity: data.count / MemoryLayout<Float>.size) { buffer, count in
            count = data.copyBytes(to: buffer) / MemoryLayout<Float>.size
        }
        return Audio(samples: samples, utterances: (dict["count"] as? NSNumber)?.intValue ?? 0)
    }

    /// WebView を閉じて、モデルのメモリを返す。次に使うときに読み込み直す。
    func unload() {
        opening?.cancel()
        opening = nil
        webView?.stopLoading()
        webView = nil
        sampleRate = nil
    }

    // MARK: - WebView

    private func page() async throws -> WKWebView {
        if let webView { return webView }
        if let opening { return try await opening.value }
        let task = Task { () throws -> WKWebView in
            let config = WKWebViewConfiguration()
            config.setURLSchemeHandler(BundleSchemeHandler(root: root), forURLScheme: Self.scheme)
            config.websiteDataStore = .nonPersistent()
            // 画面に出していない WebView も止めない（ショートカットの「テキストを読み上げる」で、アプリが裏にいる間も声を作るため）
            config.preferences.inactiveSchedulingPolicy = .none
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
            webView.navigationDelegate = self
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                navigation = continuation
                webView.load(URLRequest(url: URL(string: "\(Self.scheme)://app/index.html")!))
            }
            return webView
        }
        opening = task
        defer { opening = nil }
        let webView = try await task.value
        self.webView = webView
        return webView
    }

    private func run(_ webView: WKWebView, _ body: String, arguments: [String: Any] = [:]) async throws -> Any? {
        do {
            return try await webView.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page)
        } catch {
            // JS の例外は、その文言を出す
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw message.map { ChibiError($0) } ?? error
        }
    }

    private func finishNavigation(_ error: Error?) {
        guard let navigation else { return }
        self.navigation = nil
        if let error { navigation.resume(throwing: error) } else { navigation.resume() }
    }
}

extension ChibiEngine: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishNavigation(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishNavigation(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishNavigation(error)
    }

    /// WebKit のプロセスが落ちたとき（メモリ不足など）は、次に使うときに作り直す。
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // ページを開いている途中なら、開くのを待っているところに知らせる（知らせないと、待ち続けて読み上げられなくなる）
        finishNavigation(ChibiError("chibi の WebView が止まりました"))
        guard webView === self.webView else { return }
        self.webView = nil
        sampleRate = nil
    }
}

struct ChibiError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// chibi://app/<パス> を、Chibi.bundle の中のファイルとして返す。フォルダーの外は返さない。
/// ES モジュールと WebAssembly は MIME の型が合わないと読めないので、拡張子から付ける。
private final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let file = root.appending(path: String(url.path.drop(while: { $0 == "/" }))).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!
            task.didReceive(response)
            task.didFinish()
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": Self.mimeType(file.pathExtension),
            "Content-Length": String(data.count),
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private static func mimeType(_ ext: String) -> String {
        switch ext {
        case "html": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "wasm": "application/wasm"
        case "tsv": "text/tab-separated-values; charset=utf-8"
        case "json": "application/json"
        default: "application/octet-stream"
        }
    }
}
