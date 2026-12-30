# local-llm-tools

ローカル LLM（`fm` / Ollama）に質問・翻訳する `ask`、読み上げの `speak`、文字起こしの `listen` です。使い方は README.md を参照してください。

## 構成

- `bin/ask`: 質問・翻訳の CLI（Python 3、標準ライブラリだけ）。LLM の選択（fm / Ollama）、会話の履歴（`~/.local/state/ask/<名前>.json`）、長文の分割翻訳を 1 ファイルで持つ
- `install.sh`: `ask` と `speak` のシンボリックリンクを `~/.local/bin`（引数で変えられる）に置き、設定ファイル（`~/.config/local-llm-tools/config`）がなければ作り、chibi-runtime を取得し、読み上げサーバーと chibi-tts 版をビルドする（chibi-tts 版は allow-jit を付けて署名し直す）。PATH に入っていなければ足し方を表示する（`.zshrc` は書き換えない）
- `scripts/fetch-chibi-runtime.sh`: chibi-runtime（npm）の固定した版を curl で取り、SHA-256 を確かめて、Chrome 拡張（既定。`speak --engine chibi` もここを読む）か iOS のアプリ（`ios`）に置く。chibi-runtime は git に入れない。`install.sh` が呼ぶ
- `scripts/package-extension.sh`: Chrome 拡張の zip（chibi-runtime と LICENSE 入り）を `dist/` に作る
- `bin/speak`: 読み上げの入口。引数の解析と設定の読み込みを行い、読み上げに使うもの（`--engine`、既定 `irodori`）に応じて、`tts/speak_client.py`（irodori）、`tts/chibi` の `chibi-speak`（chibi）、`say` を呼ぶ
- `tts/speak_client.py`: 読み上げサーバーに接続し（なければ起動し）、返ってくる WAV を順に再生する。標準ライブラリだけで書く
- `tts/coreml/`: 読み上げサーバー（Swift Package、`irodori-coreml-server`）。Unix ソケット（`~/.local/state/local-llm-tools/speak.sock`）で 1 行の JSON を受け取り、まとまりごとの WAV のパスを 1 行ずつ返す。Irodori-TTS v5-Small-MF の Core ML 移植（Corvelis/irodori-tts-coreml、コミットで固定）を使う。速さは生成後に AVAudioUnitTimePitch で変える。`swift build -c release --package-path tts/coreml` でビルドし、`.build/` は git 管理外
- `tts/chibi/`: speak の chibi-tts 版（Swift Package、`chibi-speak`）。Chrome 拡張と同じ chibi-runtime（`chrome-extension/extension/vendor/chibi-runtime/`）を、macOS 標準の JavaScriptCore（JSContext）で動かす。JSContext にない ES モジュールは、chibi-runtime が使う import / export の書き方だけを関数に書き換えて読み（`Prelude.swift`）、読めない書き方が残ればエラーにする。TextDecoder / TextEncoder は足し、fetch と crypto は使わない（モデルの取得と SHA-256 の確認は Swift がする）。標準入力の文を文ごとに音にし、`LLM_SPEAK_PLAYER` で鳴らす。常駐はしない。ビルドしたら `chibi-speak.entitlements`（allow-jit）を付けて署名し直す（付けないと JIT が使えず 30 倍ほど遅い）。`.build/` は git 管理外
- `bin/listen`: 文字起こしの入口（bash）。引数の解析と設定の読み込みを行い、`stt/` の `listen-transcriber` を呼ぶ
- `stt/`: 文字起こし（Swift Package、`listen-transcriber`、macOS 26 以降）。Speech.framework の SpeechAnalyzer / SpeechTranscriber でファイルかマイク（AVAudioEngine）の声を文字にし、確定した結果から順に標準出力へ出す。マイクの途中経過は、標準エラーが端末のときだけ出す。途中経過は行頭に戻って上書きするので、標準出力も同じ端末のときは、確定した区切りごとに改行してから次の途中経過を出す（改行しないと、確定した文の行まで消してしまう）。標準出力がパイプやファイルのときも、標準エラーが端末なら確定した文を標準エラーに出して画面に残す。聞いている間は端末のエコーを止める（Enter や ^C で行が送られ、途中経過が残るのを防ぐ）。外部のライブラリには頼らない。常駐サーバーは持たない（モデルは macOS が管理し、すぐ起動するため）。`swift build -c release --package-path stt` でビルドし、`.build/` は git 管理外
- `chrome-extension/`: Chrome から `ask` と `speak` を呼ぶ拡張（Manifest V3）と、Mac 側の受け口（Native Messaging のホスト、Python 3 の標準ライブラリだけ）。読み上げは、拡張に入れた chibi-tts（npm の chibi-runtime、WebAssembly）でもでき、受け口がなければそちらを使う。決まりごとは `chrome-extension/README.md`。拡張に入れた chibi-runtime は `speak --engine chibi` も使うので、版を上げたら両方を確かめる
- `ios/`: iPhone アプリ（Xcode のプロジェクト）。自分でビルドする実装例で、配布しない。構成とビルドは `ios/README.md`
- `docs/`: 計測と比較の記録。測ったら、条件（機種、OS、モデル、日付）と一緒にここへ書く。README には結論だけを書く
- `config.example`: 設定の雛形
- 設定ファイル: `~/.config/local-llm-tools/config`（`XDG_CONFIG_HOME` に従う。リポジトリの外）。ask / speak / listen とも、なければ以前の置き場所の `config.local`（git 管理外）を読む

## LLM の規約（ask）

LLM ごとに、`bin/ask` の中に次の 2 つを持ちます。LLM を足すときは、この 2 つと `choose_backend()` を更新します。

- 使えるか（`fm_available()` / `ollama_available()`）
- 答えを返す（`run_fm()` / `run_ollama()`）: 会話（`role` と `content` の並び）を受け取り、届いた分から `emit()` で出し、最後に答え全体を返す。失敗や途中で切れたときは `AskError` を投げる（このときは履歴に残さない）

会話の履歴は LLM によらず同じ JSON で持ちます。fm には、前の発言を「これまでの会話」としてテキストにまとめて渡します（fm の transcript は使わない。理由は docs/ask.md）。

## 方針

- `ask` は Python 3 の標準ライブラリだけで書く（macOS 標準の Python 3.9 でも動かす）。fm は macOS 専用だが、Ollama なら Linux でも動く
- シェルスクリプト（`bin/speak`、`bin/listen`、`install.sh`、`scripts/`）は macOS 標準の bash 3.2 でも動く書き方にする
- `speak` は macOS 専用（Core ML と `say` を使う）。Linux 対応はしない（理由は ROADMAP.md）
- `speak` の chibi は、Node・Bun・Deno・Python などの実行環境を前提にしない。macOS 標準の JavaScriptCore だけで動かす（理由は ROADMAP.md）
- `listen` は macOS 26 以降専用（SpeechAnalyzer を使う）。オプションは ask / speak と同じ意味にそろえる（`-f` は入力のファイル、`-o` は出力の保存）
- 環境固有の値（モデル名など）はコードに書かず設定ファイルに置く。ユーザーのファイルはリポジトリの外の XDG の場所に置く（設定は `~/.config`、声などのデータは `~/.local/share`、履歴・ソケット・ログは `~/.local/state`）
- stdout は回答だけにする。パイプで後続の処理に渡せるようにするため、スピナーなどを混ぜない。進み具合や警告は stderr に出す
- 終了コードは 0（成功）、1（実行時のエラー）、2（使い方の誤り）
- LLM へのプロンプトは標準入力で渡す。引数長の上限を避けるため
- 決まっている方針と今後の拡張（Chrome 拡張の翻訳、ローカル API）は ROADMAP.md にまとめている。着手する前に読む

## 動作確認

自動テストはまだありません。変更後は次を手動で確認してください。

`ask` は、本物の会話の履歴を汚さないよう `XDG_STATE_HOME` を作業用の場所に向けて確かめます。ただし `--speak` を試すときは、`XDG_STATE_HOME` を長いパスにしないでください。speak の Unix ソケットもその下に作られ、パスが長すぎる（104 バイトほどを超える）と読み上げサーバーが起動できません。

```sh
export XDG_STATE_HOME=$(mktemp -d)
bin/ask -1 "1+1は？数字だけで"
bin/ask -s t -n "私の名前はタロウです。覚えて。" && bin/ask -s t "私の名前は？"
bin/ask --log t && bin/ask --reset t
bin/ask -s t -e "明日の会議は延期になりました。" && bin/ask -s t "もっとカジュアルに"
bin/ask -1 -b ollama -m <model> "1+1は？"
bin/ask -e -f 長い文章.md        # 1200 文字を超えると段落ごとに分けて訳す
bin/ask -1 --speak "日本の首都は？"  # 表示したあと読み上げる（音を出さないなら LLM_SPEAK_PLAYER を差し替える）
```

`speak` は、音を出さずに確かめるなら `LLM_SPEAK_PLAYER` に再生しないコマンド（例: 受け取った WAV の長さだけ `sleep` するスクリプト）を指定します。サーバーのコードを変えたら、動いているサーバーを止めてから確かめてください（`pkill -f irodori-coreml-server`）。サーバーのコードを変えたら `swift build -c release --package-path tts/coreml` でビルドし直します。

```sh
echo "一文目です。二文目です。" | bin/speak
bin/speak --say -c -f a.txt "引数"   # 入力の順（引数 → 標準入力 → -c → -f）を say で確かめる
bin/speak -o out.wav --no-play "保存のテスト。" </dev/null   # 再生せずに保存（afinfo out.wav で長さを確かめる）
bin/speak -r voice.wav "参照音声のテスト。" </dev/null
bin/speak --say "say のテスト" </dev/null
bin/speak --engine chibi -c -f a.txt -o out.wav --no-play "引数" </dev/null   # chibi。入力の順と保存
bin/speak --engine chibi --voice yamato --speed 1.5 "声と速さ" </dev/null
LLM_SPEAK_CHIBI_DIR=$(mktemp -d) bin/speak --engine chibi -o out.wav --no-play "取得" </dev/null   # モデルの取得から
```

chibi の音声が正しく読めているかは、`listen -f out.wav` で文字起こしして確かめられます。chibi-runtime の版を上げたら、`speak --engine chibi` が読み込めるか（`Prelude.swift` の書き換えで足りるか）を確かめてください。

`listen` は、音声のファイルを作って確かめます（`say -v Kyoko -o a.aiff "文"` や `speak -o a.wav --no-play "文"`）。

```sh
bin/listen -f a.aiff
bin/listen -f a.aiff -f b.wav -o out.txt   # 空行をはさんで保存
bin/listen -l en-US -f en.aiff
bin/listen -f a.aiff | bin/ask -1 -e
bin/listen -t 5 </dev/null              # マイク。5 秒で終わる（部屋の音を拾う）
```

マイクの「黙ったら終わる」と Enter は、最後は人が話して確かめてください。話さずに確かめるときは、環境変数 `LISTEN_TEST_AUDIO` に音声ファイルを渡すと、マイクの代わりにそれを実時間で流します（マイクの許可も要らない）。画面にどう残るかは、tmux の中で動かして取り込むと見られます。

```sh
tmux -L t new-session -d -x 100 -y 20 "LISTEN_TEST_AUDIO=a.wav bin/listen; sleep 60"
sleep 10; tmux -L t send-keys Enter; sleep 3; tmux -L t capture-pane -p; tmux -L t kill-server
```

- speak のサーバーは、使われなかった時間を実時間（`time.time`）で数える。ソケットのタイムアウトは Mac のスリープ中に進まない時計で数えるので、それだけに頼ると、スリープを挟んだときに解放が遅れる

## コミット

- コミットの前に、秘密の値（パスワード、API キー、秘密鍵）、個人情報（メールアドレス、実名）、Apple の Team ID、個人のパスやホスト名が入っていないか確かめる
- メッセージは簡潔にし、技術的な内容だけを書く。Claude の署名は付けない
- 関係のない変更を 1 つのコミットに混ぜない
