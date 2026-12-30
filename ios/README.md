# iPhone アプリ

[local-llm-tools](../README.md) の `speak`（読み上げ）、`listen`（文字起こし）、`ask`（質問・翻訳）を、iPhone のアプリにしたものです。自分でビルドして使う実装例で、App Store などでの配布はしていません。入れるには、Mac と Xcode が要ります（下の「ビルド」）。

ターゲットは iPhone 17（iOS 26 以降）です。

タブは「会話」と「文章」の 2 つです。主に使うのは会話で、文章のタブは道具として使います。文章のタブには欄が 1 つあり、書く、貼り付ける、話す、音声ファイルのどれでも文章を入れて、下のボタンで読み上げる、翻訳する、会話で聞くを選びます。

- 会話: マイクのボタンで話しかけると、Apple の Foundation Models（端末の中の LLM）が答え、答えを読み上げます。話し終えて黙ると、自動で送ります。答えの読み上げは、答えを全部待たずに、文が出そろったところから始めます。やりとりは吹き出しで残り、会話として続きます（「新しい会話」でやり直します。会話が長くなりすぎたら、新しい会話に切り替えて続けます）。文字で聞くこともできます。「続けて話す」をオンにすると、答えを読み終えたらまた聞き始めます。考えている間や読み上げている間にマイクのボタンを押すと、それを止めて聞き始めます。Apple Intelligence に対応した端末で、設定でオンにしてください
- 読み上げ: Irodori-TTS v5 Small MF（INT8、約 1.57 GB）を Core ML で動かします。モデルはアプリ内から取得します。文ごとに合成し、できた順に再生します。速さは 0.5〜2.0 倍で変えられます。再生中はロック画面とコントロールセンターに表示され、そこから一時停止・再開・停止・10 秒戻るができます（10 秒戻るは、文章のタブとショートカットの帯にもあります。戻れるのは直前の 3 分までです）。電話などで中断されたら一時停止し、終わったら再開します。イヤホンが外れたときも一時停止します
- 読み上げのエンジン（chibi）: Irodori の代わりに [chibi-tts](https://github.com/simulacra-inc/chibi-tts) でも読み上げられます。「読み上げの設定」で選びます（下の「chibi で読み上げる」）
- 文字起こし: iOS 26 の SpeechAnalyzer を使い、マイクと音声ファイルの声を端末の中で文字にします。文章のタブの今の文章の後ろに、録音やファイルごとに改行で区切って足します。止めたあとは書き直せます
- 翻訳: iOS の Translation フレームワークで、端末の中で訳します。言語は自動で判定し、日本語は英語に、それ以外は日本語に訳します。訳は文章の下に出て、そこから読み上げとコピーができます。初めての言語の組み合わせでは、翻訳用のデータの取得を求められることがあります
- 読み上げの設定: エンジン、声、速さ、参照音声、Irodori のモデルの取得を 1 枚にまとめています。会話タブと文章のタブの歯車から開きます
- 参照音声: ファイルの追加か録音で声の見本を作り、その声で読み上げます
- 連携: 会話の吹き出しは、長押しでコピーや読み上げができます。共有、ショートカット、会話の吹き出しから読み上げた文章は、文章のタブに入ります（前の文章とその訳は置き換わります。会話の答えの自動の読み上げは入りません）
- ショートカット: 「会話を始める」「テキストを読み上げる」「クリップボードを読み上げる」を、ショートカットアプリ・Siri・アクションボタンから使えます。「会話を始める」は、会話画面を開いてすぐ聞き始めます。読み上げる 2 つは、選んだ声で読み上げます。「テキストを読み上げる」は、chibi を選んでいればアプリを開かずに、Irodori を選んでいればアプリを前面に出して読みます（GPU を使う合成はバックグラウンドではできないため。前面に出る前に確認が出ることがあります）。「クリップボードを読み上げる」は、裏ではクリップボードを読めないので、いつもアプリを前面に出します。読んでいる文章は文章のタブに入ります。アプリを前面に出して読むときは、そのタブを開きます。開かずに読むときはタブを変えず、会話のタブでは画面の上の帯に出します。会話の途中なら、会話を止めてから読み上げます。共有シートの文章は、ショートカットの「共有シートに表示」から渡せます

読み上げの `Irodori` 本体は上流の [Corvelis/irodori-tts-coreml](https://github.com/Corvelis/irodori-tts-coreml) を Swift Package として参照しています（コピーはしていません。コミットを固定しています）。モデルのライセンスと参照音声の扱いは上流の README に従ってください。

## ビルド

1. chibi-runtime と chibi のモデル（約 10 MB）を取ります。リポジトリには入れていないので、初めてのビルドの前に一度実行します（SHA-256 を確かめて `LocalLLMTools/Chibi.bundle/` の `vendor/` と `models/` に置きます）

   ```sh
   ../scripts/fetch-chibi-runtime.sh ios
   ./fetch-chibi-models.sh
   ```

2. 署名の設定ファイルを作り、自分の Team ID と Bundle Identifier を書きます。このファイルは git に入りません

   ```sh
   cp Signing.local.xcconfig.example Signing.local.xcconfig
   ```

3. Xcode で `LocalLLMTools.xcodeproj` を開き、実行先に iPhone を選んで実行します（無料の Personal Team で動きます。7 日で署名が切れるので、切れたら再インストールします）

Team は、Xcode の Signing & Capabilities では選ばないでください。選ぶと Team ID が `project.pbxproj` に書き込まれ、git の変更に混ざります。

### Team ID を設定ファイルに移す

Team ID が分からないときや、すでに Xcode で Team を選んだときは、`project.pbxproj` に書き込まれた値を移せます（分からないときは、先に Xcode で一度 Team を選びます）。`ios/` で実行します。

```sh
sed -n 's/.*DEVELOPMENT_TEAM = \([A-Z0-9]\{10\}\);.*/\1/p' LocalLLMTools.xcodeproj/project.pbxproj | sort -u
```

出た値（英数字 10 文字）を `Signing.local.xcconfig` の `DEVELOPMENT_TEAM` に書きます。`git diff LocalLLMTools.xcodeproj/project.pbxproj` で、残したい変更がほかにないことを確かめてから、元に戻します。

```sh
git restore LocalLLMTools.xcodeproj/project.pbxproj
```

## chibi で読み上げる

chibi は、[chibi-runtime](https://github.com/simulacra-inc/chibi-runtime) 0.3.0（Apache-2.0）の WebAssembly 版の chibi-tts を、アプリの中の見えない WKWebView で動かします。Chrome 拡張（[`chrome-extension/`](../chrome-extension/README.md)）と同じ runtime とモデルです。

- モデル（chibi-tts と、読みを付ける chibi-yomi の int4、英単語の読みの辞書。モデルも Apache-2.0）はアプリに同梱します。取得の操作は要らず、ネットにもつながりません
- 読み上げのエンジンの既定は chibi です（声は `yamato`、速さは 1.25 倍）。一度選んだエンジンと声は覚えておきます。速さはアプリを起動するたびに 1.25 倍に戻ります
- 声は `mio` と `yamato` から選びます。速さは Irodori と同じ欄を使います（再生の側で速さを変えます）
- 参照音声は Irodori だけのものです。chibi では使いません
- 日本語の文を読みます。読めない文（記号だけの文など）は飛ばし、飛ばしたことを画面に出します
- 最後の読み上げから 5 分使わなければ、WebView を閉じてメモリを返します。次の読み上げで読み込み直します
- ショートカットの「テキストを読み上げる」では、アプリを開かずに合成します。裏で WebView が止められたときは、アプリを開くと続きを読みます。そのほかは、Irodori と同じく、合成はアプリが前面にある間だけします（WebView は WebKit の別プロセスで動き、バックグラウンドでは止められることがあるため）。合成済みの分は、画面を閉じても再生を続けます

iOS では、アプリの中の JavaScriptCore（JSContext）は JIT を使えず、WebAssembly も動きません。WKWebView なら、JIT を使える WebKit の別プロセスで動きます。ただし、端末で「ロックダウンモード」をオンにしていると、WebView でも JIT と WebAssembly が止まり、chibi は使えません（そのときは Irodori を使います）。

構成:

- `LocalLLMTools/Chibi.bundle/`: WebView で開くもの。`.bundle` にしてあるので、Xcode はフォルダーの構造を保ったままアプリに入れます
  - `index.html` / `chibi.mjs`: chibi-runtime を読み込み、文章を音にして Swift に返す（音は WebView では鳴らさない）
  - `vendor/chibi-runtime/`: npm の chibi-runtime のうち、読み上げに使う JS と WebAssembly。`../scripts/fetch-chibi-runtime.sh ios` が置く（git には入れない）。書き換えない。版を上げるときは、そのスクリプトの版と SHA-256 を変えて実行し、`fetch-chibi-models.sh` の URL と SHA-256 も新しい `js/catalog.mjs` に合わせる
  - `models/`: `fetch-chibi-models.sh` が置くモデル（git には入れない）
- `LocalLLMTools/ChibiEngine.swift`: WebView を作り、`chibi://app/` で `Chibi.bundle` の中のファイルを返し（MIME の型を拡張子から付ける）、`callAsyncJavaScript` で合成を頼む

## 音声の使い分け

読み上げ、文字起こし、参照音声の録音は、同時には動きません。あとから始めたほうが優先され、前のものは止まります（読み上げ中にマイクで聞き始めると、読み上げは止まります）。
