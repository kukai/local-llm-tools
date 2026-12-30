# local-llm-tools

ローカルの LLM、読み上げ、文字起こしを、Mac、ブラウザ、iPhone で動かす研究リポジトリです。質問も音声も、基本は端末の中で処理します。

すぐ使える道具として、Mac のコマンドと Chrome 拡張があります。

- `ask`: LLM に質問する、翻訳する。macOS の `fm`（Apple Foundation Models）か Ollama を使う
- `speak`: 文章を読み上げる。Irodori-TTS、chibi-tts、macOS の `say` を使う
- `listen`: 音声ファイルやマイクの声を文字にする。macOS の SpeechAnalyzer を使う
- Chrome 拡張: ページで選んだ文を読み上げる

```sh
ask Pythonでリストを逆順にするには?
ask -e 明日の会議は延期になりました       # 英訳
speak "こんにちは"
listen -f 会議.m4a | ask "要点を3行で"    # 文字起こしして要約
```

くわしい使い方は、下の[質問・翻訳（ask）](#質問翻訳ask)、[読み上げ（speak）](#読み上げspeak)、[文字起こし（listen）](#文字起こしlisten)にあります。

| 場所 | 内容 |
| --- | --- |
| ルート（`bin/`、`tts/`、`stt/`） | Mac のコマンド `ask`、`speak`、`listen` |
| [`chrome-extension/`](chrome-extension/README.md) | Chrome 拡張 |
| [`ios/`](ios/README.md) | iPhone アプリ。自分でビルドする実装例で、アプリとしては配布しない |
| [`docs/`](docs/README.md) | 計測と比較の記録 |

## 道具の入れ方

### Mac のコマンド

必要なもの:

- Apple Silicon の Mac
- `ask`: Python 3 と、macOS 27 以降（`fm` が入っている）か [Ollama](https://ollama.com/)
- `speak`: Irodori-TTS を使うには macOS 15 以降と Xcode。なければ macOS の `say` で読み上げる
- `listen`: macOS 26 以降と Xcode

clone して、`install.sh` を実行します。

```sh
git clone https://github.com/kukai/local-llm-tools.git
cd local-llm-tools
./install.sh
```

コマンドは clone した場所へのリンクなので、入れたあともフォルダーは消さないでください。動くかどうかは、次で確かめられます。

```sh
ask -1 "1+1は？数字だけで"
speak --say "こんにちは"
speak "こんにちは"          # Irodori-TTS。初回はモデル（約 1.5 GB）を取得する
listen -t 5                # マイクで 5 秒聞き取る
```

新しくするときは、`git pull` してから `./install.sh` をもう一度実行し、動いている読み上げサーバーを `pkill -f irodori-coreml-server` で止めます。

Linux では、`ask` だけを Ollama で使えます。同じ `install.sh` で入ります。

#### install.sh がすること

`install.sh` は次のことをします。何度実行してもかまいません。

1. 環境を確かめる（macOS、Apple Silicon、python3、fm、Ollama）
2. `ask`、`speak`、`listen` のシンボリックリンクを `~/.local/bin` に置く（`./install.sh <場所>` で変えられる）
3. 設定ファイル `~/.config/local-llm-tools/config` がなければ `config.example` から作る
4. chibi-runtime（Chrome 拡張と `speak --engine chibi` が使う WebAssembly）を取得し、SHA-256 を確かめる
5. speak の読み上げサーバーと chibi-tts 版、listen の文字起こしをビルドする（Xcode がなければ飛ばし、speak は `say` で読み上げる。listen は macOS 26 以降だけ）
6. `~/.local/bin` が PATH に入っているかを確かめる。入っていなければ、`~/.zshrc` に足す 1 行を表示する（自分では書き換えない）

手でやる場合（リポジトリのルートで実行します）:

```sh
mkdir -p ~/.local/bin
ln -s "$PWD/bin/ask" ~/.local/bin/ask
ln -s "$PWD/bin/speak" ~/.local/bin/speak
ln -s "$PWD/bin/listen" ~/.local/bin/listen
mkdir -p ~/.config/local-llm-tools && cp config.example ~/.config/local-llm-tools/config
scripts/fetch-chibi-runtime.sh                     # Chrome 拡張と speak --engine chibi が使う chibi-runtime
swift build -c release --package-path tts/coreml   # speak の読み上げサーバー
swift build -c release --package-path tts/chibi     # speak --engine chibi（次の行の署名も要る）
codesign -f -s - --entitlements tts/chibi/chibi-speak.entitlements tts/chibi/.build/release/chibi-speak
swift build -c release --package-path stt          # listen の文字起こし（macOS 26 以降）
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc   # PATH に入っていなければ
```

#### 設定ファイル

設定は `~/.config/local-llm-tools/config`（`XDG_CONFIG_HOME` を設定していればその下）に書きます。書ける項目と説明は `config.example` にあります。同じ名前の環境変数があれば、そちらが優先されます。

以前は、このディレクトリの `config.local` に置いていました。新しい場所に設定ファイルがなければ、今も `config.local` を読みます。移すときは次のようにします（`install.sh` も移し方を表示します）。

```sh
mkdir -p ~/.config/local-llm-tools && mv config.local ~/.config/local-llm-tools/config
```

#### zsh と Ollama の設定

zsh では、`?` や `*` を含む質問がファイル名として展開されないよう、`~/.zshrc` に `alias ask='noglob ask'` を足すと便利です。

Ollama を使う場合は、設定ファイルの `LLM_OLLAMA_MODEL` に `ollama list` の NAME を書き、`ask -b ollama` で使うか、`LLM_BACKEND="ollama"` にします。

### Chrome 拡張

拡張だけなら、Mac の `speak` がなくても、選んだ文を chibi-tts で読み上げられます。Mac でなくても使えるつくりですが、Windows の Chrome ではまだ確かめていません。

1. clone したフォルダーで `scripts/fetch-chibi-runtime.sh` を実行する（`install.sh` を実行してあれば要らない）
2. Chrome で `chrome://extensions` を開き、右上の「デベロッパー モード」をオンにする
3. 「パッケージ化されていない拡張機能を読み込む」で `chrome-extension/extension/` を選ぶ
4. ページの文を選んで右クリックし、「選んだ文を読み上げる」を選ぶ。初回はモデル（約 10 MB）を取得する

Mac の `speak`（Irodori-TTS）で読み上げるには、受け口の登録も要ります。手順は [chrome-extension/README.md](chrome-extension/README.md) にあります。

### iPhone アプリ

配布はしていません。Xcode で自分の iPhone に入れます。手順は [ios/README.md](ios/README.md) にあります。

## 環境ごとにできること

| | Mac のコマンド | Chrome 拡張 | iPhone アプリ（iOS 26 以降） |
| --- | --- | --- | --- |
| 質問・会話 | `ask`: `fm`、Ollama | — | Apple Foundation Models |
| 翻訳 | `ask -e` / `-j`: `fm`、Ollama | 予定 | Translation フレームワーク |
| 読み上げ | `speak`: Irodori-TTS、chibi-tts、`say` | chibi-tts。Mac では `speak` も | Irodori-TTS、chibi-tts |
| 文字起こし | `listen`: SpeechAnalyzer | — | SpeechAnalyzer |

- Linux で動くのは、Ollama を使う `ask` だけです
- 必要なモデルを取得したあとの処理は端末の中で済みます。例外は `ask -m pcc` で、Apple の Private Cloud Compute に送って処理します

## 研究の記録

道具を作る途中で測った速さ、メモリ、質の比較を [docs/](docs/README.md) に残しています。どれも MacBook Air（M2、メモリ 16 GB）での結果です。

- [ask](docs/ask.md): `fm` の翻訳は Ollama（`qwen3.5:4b-mlx`）とおおむね同じ質で、1.5〜3 倍速かった
- [speak](docs/speak.md): Irodori-TTS を PyTorch から Core ML に替えると、約 3.5 倍速くなり、メモリは約 20 分の 1 になった。chibi-tts は起動から約 0.1 秒で読み始める
- [listen](docs/listen.md): SpeechAnalyzer は、17 分の音声を約 15 秒で文字にした

これから足すものは [ROADMAP.md](ROADMAP.md) にあります。

## 質問・翻訳（ask）

```sh
ask Pythonでリストを逆順にするには?
ask じゃあタプルの場合は?               # 会話の続き
ask -e 明日の会議は延期になりました       # 英訳
ask もう少しカジュアルに                 # 直前の訳を直す
ask -c -e | pbcopy                      # クリップボードを英訳してクリップボードへ
git diff --staged | ask -n コミットメッセージを1行で
ask -f a.md -f b.md 違いは?
ask --speak 明日の天気の話題を一言で       # 答えを表示したあと、読み上げる
ask --speak --speed 1.5 -e おはようございます  # 読み上げの速さを変える
ask -1 "1+1は？" | speak                 # 読み上げだけ（画面には出さない）
```

| オプション | 内容 |
| --- | --- |
| `-e` / `-j` | 英訳 / 和訳。同じ会話の中で訳すので、続けて直せる。長い本文（既定 1200 文字超）は段落ごとに分けて訳す |
| `-f ファイル` | ファイルの内容を本文に足す。何回でも |
| `-c` | クリップボードの内容を本文に足す（macOS） |
| `-n` | 会話をリセットしてから送る |
| `-s 名前` | 名前付きの別の会話を使う（省略時は `default`） |
| `-1` | 会話の履歴を使わず、1 回だけ質問する（スクリプト向け） |
| `--speak` | 答えを表示したあと、`speak` で読み上げる。Markdown の記号は読まず、コードブロックは「コードは省略します」とだけ言う。読み上げの前に会話の履歴を保存するので、途中で止めても会話は残る |
| `--speed N` | `--speak` で読み上げる速さの倍率（speak の `--speed` に渡す）。省略時は `LLM_SPEAK_SPEED`（既定 1.25）。`--speak` なしで使うとエラー |
| `-b fm\|ollama` | 使う LLM の種類（下の「LLM とモデルの選び方」） |
| `-m モデル` | その LLM の中のモデル（下の「LLM とモデルの選び方」） |
| `--log [名前]` | 会話の履歴を表示する |
| `--reset [名前]` | 会話の履歴を消す |
| `-h` | ヘルプ |

- 本文は「引数 → 標準入力 → `-c` → `-f`」の順に、空行をはさんでつなげます。標準入力はパイプかリダイレクトのときだけ読みます
- 答えは標準出力に、届いたそばから出します（最後は改行で終わる）。進み具合や警告は標準エラーに出すので、パイプの先には答えだけが渡ります
- 最後の発言から `ASK_TTL_MIN` 分（既定 30 分）使わないと、新しい会話になります。会話の履歴は `~/.local/state/ask/<名前>.json` に平文で保存します（fm と Ollama で同じ形）
- 終了コードは 0（成功）、1（LLM につながらない、途中で切れた、など）、2（使い方の誤り）。失敗したときは会話の履歴に残しません
- 本文が `-` で始まるときは `ask -- -1は?` のように `--` で区切ります

### LLM とモデルの選び方

`-b` は LLM の種類を、`-m` はその LLM の中のモデルを選びます。

| | 選ぶもの | 指定できる値 | 省略したとき |
| --- | --- | --- | --- |
| `-b` | LLM の種類 | `fm` / `ollama` | `LLM_BACKEND`。それも空なら、`fm` → `ollama` の順で使える方 |
| `-m` | その LLM の中のモデル | fm: `system`（オンデバイス）か `pcc`（Private Cloud Compute。処理は端末の外で行われる）<br>Ollama: `ollama list` の NAME | fm は `LLM_FM_MODEL`（既定 `system`）、Ollama は `LLM_OLLAMA_MODEL` |

```sh
ask 質問                              # 既定（ふつうは fm の system）
ask -b ollama 質問                    # Ollama。モデルは LLM_OLLAMA_MODEL
ask -b ollama -m qwen3.5:4b-mlx 質問  # Ollama の qwen3.5:4b-mlx
ask -m pcc 質問                       # fm の pcc（処理は端末の外。使えないことがある。下の注意）
```

- `-m` の名前は、`-b` で選んだ（または省略時に選ばれた）LLM に合わせます。合わないとエラーになり、終了コード 1 で終わります。例: `ask -b ollama -m pcc 質問` は、Ollama に `pcc` というモデルがないのでエラー
- Ollama を使うときにモデル名がどこにもない（`-m` も `LLM_OLLAMA_MODEL` も空）と、エラーになります
- fm の `pcc` は、使えないことがあります。使えるかどうかは `fm models` で確かめられます（使えなければ `pcc` に ✗ が付く）。2026-12-16 に macOS 27.2 の MacBook Air（M2）で試したときは、Terminal.app からでも「Private Cloud Compute is not available in this context. Please use the Terminal app.」というエラーで使えませんでした（理由は不明）

## 読み上げ（speak）

macOS 専用です。ローカル TTS の Irodori-TTS（v5-Small-MF の Core ML 版）で読み上げ、使えないときは macOS の `say` で読み上げます。`--engine chibi` で、軽くてすぐ読み始める chibi-tts でも読み上げられます（下の「chibi で読み上げる」）。

```sh
speak "こんにちは"
ask -1 "Swift とは？" | speak
speak -c                     # クリップボードを読み上げる
speak -f note.txt            # ファイルを読み上げる
speak -o voice.wav --no-play --speed 1.0 "…"   # 読み上げずに WAV に保存する
speak -r voice.wav "参照音声と同じ声で読み上げます"
speak --say "すぐ読み上げたいときは say を使います"
speak --engine chibi "chibi-tts で読み上げます"
speak --engine chibi --voice yamato --speed 1.2 -f note.txt
```

| オプション | 内容 |
| --- | --- |
| `-c` | クリップボードの内容を読み上げる文に足す |
| `-f ファイル` | ファイルの内容を読み上げる文に足す。何回でも |
| `--engine` | 読み上げに使うもの。`irodori`（Irodori-TTS）、`chibi`（chibi-tts）、`say`。省略時は `LLM_SPEAK_ENGINE`（既定 `irodori`） |
| `-r` | Irodori の声を固定するための参照音声（WAV）。省略時は `LLM_SPEAK_REF_WAV`。chibi では使えない |
| `--voice` | chibi の声（`mio` か `yamato`）。省略時は `LLM_SPEAK_CHIBI_VOICE`（既定 `mio`）。chibi のときだけ使える |
| `-o ファイル` | 読み上げた音声を 1 つの WAV に保存する（まとまりごとの音声をつなげる）。保存されるのは速さを変えたあとの音声。`say` のときや、Irodori・chibi が使えずに `say` に切り替わったときは使えない |
| `--no-play` | `-o` と一緒に使い、読み上げずに保存だけする |
| `--speed` | 話す速さの倍率。省略時は、Irodori なら `LLM_SPEAK_SPEED`（既定 1.25）、chibi なら `LLM_SPEAK_CHIBI_SPEED`（既定 1.0。0.25〜4）。`say` には効かない |
| `--say` | `--engine say` と同じ。macOS の `say` ですぐ読み上げる |
| `-h` | ヘルプ |

### 必要なもの

macOS 15 以降と Xcode（Swift）が必要です。読み上げサーバーのビルドは `install.sh` が行います（上の「道具の入れ方」）。初めて読み上げるとき、モデル（INT8、約 1.5 GB）を Hugging Face から `~/Library/Caches/irodori-tts-coreml`（`LLM_SPEAK_COREML_DIR`）に取得します。

読み上げサーバーがビルドされていないときは、`say` で読み上げます。

読み上げる文は、ask と同じく「引数 → 標準入力 → `-c` → `-f`」の順に、空行をはさんでつなげます。標準入力はパイプかリダイレクトのときだけ読みます。

### chibi で読み上げる

`speak --engine chibi` は、[chibi-tts](https://github.com/simulacra-inc/chibi-tts) で読み上げます。Chrome 拡張と同じ chibi-runtime（npm の WebAssembly 版、`chrome-extension/extension/vendor/chibi-runtime/`）を、macOS 標準の JavaScriptCore で動かします（`tts/chibi/` の `chibi-speak`）。Node などは要りません。

- Irodori より軽く、すぐ読み始めます。M2 の MacBook Air で、起動から最初の音まで約 0.1 秒、約 190 秒分の文章を約 5 秒で音にしました。メモリは長い文章でも 200 MB 足らずです。常駐はしません
- 声は `mio` と `yamato` の 2 つ（`--voice`）。参照音声（`-r`）で声を変えることはできません
- 初めて読み上げるとき、モデル（chibi-tts と、読みを付ける chibi-yomi。合わせて約 10 MB）を Hugging Face から `~/Library/Caches/chibi-runtime`（`LLM_SPEAK_CHIBI_DIR`）に取得します。取るときも読むときも、chibi-runtime のカタログにある大きさと SHA-256 と照らし合わせます
- 日本語の文を読みます。記号だけの文は読み飛ばし、読める文が 1 つもなければエラーになります
- 毎回 chibi で読み上げるなら、設定ファイル（`~/.config/local-llm-tools/config`）に `LLM_SPEAK_ENGINE="chibi"` と書きます。`ask --speak` もこれに従います

chibi-runtime の取得（`scripts/fetch-chibi-runtime.sh`）とビルドは `install.sh` がします。手でビルドしたときは、JIT を使えるよう、`allow-jit` を付けて署名し直してください。ビルドするたびに署名が付け直されるので、そのつど要ります。署名し直さないと WebAssembly がインタプリタで動き、30 倍ほど遅くなります（そのときは「JIT を使えないので遅くなります」と出ます）。

```sh
swift build -c release --package-path tts/chibi
codesign -f -s - --entitlements tts/chibi/chibi-speak.entitlements tts/chibi/.build/release/chibi-speak
```

### 声を固定する

Irodori の声は、参照音声を指定しないと読み上げごとに変わることがあります（1 回の読み上げの中では変わりません）。毎回同じ声にするには、気に入った声を参照音声にします。

1. 何度か読み上げて、気に入った声を WAV に保存する。参照音声は 5 秒以上あるとよい。速さを変えた音声を参照にしないよう、`--speed 1.0` で保存する

   ```sh
   speak -o ~/voice-1.wav --no-play --speed 1.0 "今日はいい天気ですね。散歩に出かけるのにちょうどいい日です。"
   afplay ~/voice-1.wav      # 聞いて確かめる。気に入らなければ、もう一度作る
   ```

2. 気に入った WAV を消されない場所に置き、設定ファイルに書く

   ```sh
   mkdir -p "$HOME/Library/Application Support/local-llm-tools"
   cp ~/voice-1.wav "$HOME/Library/Application Support/local-llm-tools/voice.wav"
   ```

   ```sh
   # ~/.config/local-llm-tools/config
   LLM_SPEAK_REF_WAV="$HOME/Library/Application Support/local-llm-tools/voice.wav"
   ```

3. 動いている読み上げサーバーを止める（参照音声の設定は、サーバーを起動したときにだけ読む）

   ```sh
   pkill -f irodori-coreml-server
   ```

次の `speak`（`ask --speak` も）から、その声で読み上げます。その回だけ別の声にするなら `-r 別の.wav` を付けます。自分以外の人の声を録音して参照音声にするときは、本人の同意を得てください。

### 仕組み

- 初めて使うと、読み上げサーバー（`tts/coreml` の `irodori-coreml-server`）を起動します。モデルの読み込みに約 15 秒かかります
- サーバーは起動したまま残り、次からはすぐ（約 1 秒で）読み上げを始めます。`LLM_SPEAK_IDLE_MIN` 分（既定 10 分）使われなければ終了し、メモリを解放します。Mac を再起動した後も、次の `speak` で自動で起動します
- テキストを文の区切りで 40 文字程度のまとまりに分け、1 つ目を再生している間に次のまとまりを生成します。短い文を 1 つずつ作ると間が空くので、短い文はまとめて生成します
- 参照音声を指定していなければ、1 つ目のまとまりの声を 2 つ目以降の参照音声にして、途中で声が変わらないようにします。ただし、読み上げごとに声は変わることがあります。毎回同じ声にするには `-r` か `LLM_SPEAK_REF_WAV` を指定します
- サーバーのログは `~/.local/state/local-llm-tools/speak-server.log` にあります。止めるときは `pkill -f irodori-coreml-server` です。speak を更新したときも、動いているサーバーを一度止めてください（古いサーバーは新しい設定を知らないため）

## 文字起こし（listen）

音声や動画のファイル、またはマイクの声を文字起こしし、結果を標準出力に出します。macOS 26（Tahoe）以降の SpeechAnalyzer / SpeechTranscriber を使い、音声は端末の外に出ません。

```sh
listen -f 会議.m4a                     # 文字起こしして表示
listen -f 会議.m4a -o 会議.txt         # ファイルに保存
listen -f 会議.m4a | ask "要点を3行で"  # 要約
listen -f memo.m4a | ask -e            # 英訳
listen -l en-US -f talk.mp4            # 英語の音声
listen                                 # マイクから聞き取る
listen | ask -e                        # 話した内容を英訳する
listen | ask -1 | speak                # 話して質問し、答えを読み上げる
```

| オプション | 内容 |
|---|---|
| `-f file` | 文字起こしするファイル（何回でも。空行をはさんで順に出す）。wav、m4a、mp4 などの音声・動画。省略するとマイクから聞き取る |
| `-l locale` | 言語（省略時は設定ファイルの `LLM_LISTEN_LOCALE`、既定 `ja-JP`） |
| `-o file` | 結果を標準出力ではなくファイルに保存する |
| `-t sec` | マイク: 聞く時間の上限（秒） |
| `--silence sec` | マイク: 話したあとこの秒数黙ったら終わる（省略時は `LLM_LISTEN_SILENCE`、既定 3。0 なら黙っても終わらない） |

- 確定した文から順に出すので、長いファイルでも少しずつ結果が出ます。M2 の MacBook Air で、17 分の音声を約 15 秒で文字にしました
- 初めて使う言語は、モデルの取得に時間がかかります（macOS が管理するので、listen の側に置き場所はありません）
- 数は「10時」のように数字になり、英単語はカタカナになることがあります。英語・記号・表が多く混じる音声や、速すぎる音声は、その部分が抜けることがあります

マイクで聞き取るとき:

- 「話してください」と出てから話します（聞き始めるまで 3 秒ほどかかります）。聞き取り中の文字は、端末に薄く途中経過として出ます。標準出力に出るのは確定した文だけです。画面に出すときは確定した区切りごとに改行し、パイプやファイル（`-o`）には改行せずにつなげて渡します。パイプやファイルに渡すときも、確定した文は画面に残ります
- Enter、Ctrl-C、黙る（`--silence`）、`-t` のどれかで終わり、それまでに聞いた分を出します
- パイプの途中（`listen | ask -e` など）で Ctrl-C を押すと、後ろの `ask` も止まります。Enter か、黙って終えてください
- 初めて使うときは、ターミナルのアプリにマイクの使用許可を求められます。断ったときは、システム設定 → プライバシーとセキュリティ → マイク で許可します

## 注意点

- `fm` のモデルは `system`（オンデバイス）と `pcc`（Private Cloud Compute）を選べます。`pcc` は処理が端末の外で行われます
- fm は技術文で用語の訳がぎこちなくなることがあります。気になるときは `ask -b ollama -e ...` で Ollama に替えられます

## ライセンス

このリポジトリのコードは [MIT License](LICENSE) です。使っている第三者のソフトウェアとモデルの権利表示、Irodori-TTS の利用条件は [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります。
