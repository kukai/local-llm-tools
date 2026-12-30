# Chrome 拡張

Chrome から Mac の `ask` と `speak` を呼ぶための拡張と、Mac 側の受け口（ネイティブホスト）です。Chrome の Native Messaging を使います。Web ページからは呼べず、登録した拡張だけが受け口を起動できます。

受け口は必須ではありません。拡張を Chrome に読み込むだけで、読み上げは拡張に入れた [chibi-tts](https://github.com/simulacra-inc/chibi-tts)（[chibi-runtime](https://github.com/simulacra-inc/chibi-runtime) の WebAssembly 版）で動きます。受け口を登録すると、Mac の `speak`（Irodori）でも読み上げられます。

できること:

- 読み上げ: ページの文を選んで右クリックし、「選んだ文を読み上げる」を選ぶ。読み上げ中に別の文を選ぶと、前の読み上げを止めてから読み上げる。止めるときは、拡張のアイコンを右クリックして「読み上げを止める」を選ぶ
- 読み上げのエンジン: 拡張のアイコンを押すと出る画面で、「自動」（既定）、「Irodori（Mac の speak）」、「chibi（拡張だけで動く）」から選ぶ。自動は、受け口があれば Irodori、なければ chibi で読み上げる。Irodori を選んでいても、受け口が見つからない（登録していない）ときは chibi で読み上げ、拡張のアイコンにマウスを重ねるとそう出る
- 読み上げの速さと声: 拡張のアイコンを押すと出る画面で選ぶ。同じ欄は、アイコンの右クリックの「オプション」や、`chrome://extensions` の拡張の「詳細」→「拡張機能のオプション」でも開ける。選んだらすぐ保存され、次の読み上げから使う。「この設定で試す」で聞き比べられる
- 確認: 拡張のアイコンを押すと、いちばん上に、受け口につながるかと `ask` / `speak` が見つかるかを表示する。受け口がなければ、chibi で読み上げることと、Mac なら登録のコマンド（この拡張の ID 入り）を出す

右クリックからの翻訳は、この後で足します（Mac の `ask` を使うので、受け口が要ります）。

読み上げは、速さと声を「設定どおり」にしていれば `speak` と同じ設定（設定ファイル `~/.config/local-llm-tools/config` の `LLM_SPEAK_SPEED` と `LLM_SPEAK_REF_WAV`）を使います。エンジンは拡張で選んだものを使い、設定ファイルの `LLM_SPEAK_ENGINE` は使いません。

Irodori では、初めてと、しばらく使わなかった後は、読み上げが始まるまで 15 秒ほどかかります。うまくいかないと拡張のアイコンに「!」が付き、マウスを重ねると理由が出ます。`speak` のエラーは `~/.local/state/local-llm-tools/chrome-host.log` に残ります。

### chibi で読み上げる

chibi は Mac 側を使わず、拡張の中で読み上げます。Chrome 116 以降が要ります。Mac でなくても使えるつくりですが、Windows の Chrome ではまだ確かめていません。

- 声は `mio` と `yamato` の 2 つから選ぶ（Irodori の声とは別に覚える）。速さは Irodori と同じ欄を使い、「設定どおり」なら 1.0 倍
- 初めての読み上げで、モデル（chibi-tts と、読みを付ける chibi-yomi。合わせて約 10 MB）を Hugging Face から取り、拡張の Cache Storage に置く。2 回目からはネットにつながらなくても読み上げられる。どちらのときも、chibi-runtime が大きさと SHA-256 を確かめる
- 接続先を絞っているネットワークでは、`huggingface.co` と、そこからの転送先（2026-12-30 に確かめたときは `us.aws.cdn.hf.co`。地域などで変わりうる）の両方を許可する。どちらかが止められていると、初めての読み上げが「chibi のモデルを用意できません」になる
- 日本語の文を読む。記号だけの文などは読めず、アイコンに「!」が付く
- 最後の読み上げから 5 分使わなければ、chibi の画面（offscreen document）を閉じてメモリを返す。次の読み上げでモデルをキャッシュから読み直す（0.3 秒ほど）
- 「読み上げを止める」は Irodori と chibi の両方を止める

### 声を足す

声（参照音声の WAV）は `~/.local/share/local-llm-tools/voices/` に置くと、拡張のアイコンを押した画面（とオプション画面）で選べるようになります。ファイル名（`.wav` を除く）がそのまま一覧に出ます。作り方は親ディレクトリの README の「声を固定する」と同じで、たとえば次のようにします。

```sh
mkdir -p ~/.local/share/local-llm-tools/voices
speak -o ~/.local/share/local-llm-tools/voices/落ち着いた声.wav --no-play --speed 1.0 "参照音声にする文です。"
```

拡張で選んだ声は読み上げのたびに `speak -r` で渡すので、切り替えても読み上げサーバーを止める必要はありません（設定ファイルの `LLM_SPEAK_REF_WAV` を書き換えたときだけ、サーバーを一度止めます）。

## 構成

- `extension/`: Chrome 拡張（Manifest V3）。権限は `nativeMessaging`、`contextMenus`（右クリックのメニュー）、`storage`（選んだエンジン、速さ、声を覚える）、`offscreen`（chibi の音を鳴らす）、`activeTab` と `scripting`（右クリックのメニューを押したときに、そのタブで選んでいる文を読む）だけ
  - `background.js`: 右クリックのメニュー。エンジンを選び、Irodori ならホストへ、chibi なら offscreen document へ頼む
  - `offscreen.html` / `offscreen.js`: chibi の音を鳴らす画面。サービスワーカーは音を鳴らせないので使う。Worker が文ごとに作った音を、届いた順に AudioContext で鳴らす
  - `chibi-worker.js`: chibi-tts で文を音にする Worker（ES モジュール）。文と文の間で止める合図を受け取る
  - `vendor/chibi-runtime/`: npm の chibi-runtime（Apache-2.0）のうち、読み上げに使う JS と WebAssembly（chibi-tts と chibi-yomi、SIMD 版と relaxed SIMD 版）。git には入れず、親ディレクトリの `scripts/fetch-chibi-runtime.sh` が、固定した版を取って SHA-256 を確かめてから置く。書き換えない。版を上げるときは、そのスクリプトの版と SHA-256 を変えて実行する。`speak --engine chibi`（親ディレクトリの `tts/chibi/`）もここを読むので、版を上げたら speak でも読み上げを確かめる
- `host/llm_tools_host.py`: ネイティブホスト（Python 3、標準ライブラリだけ）。Chrome が拡張からの呼び出しごとに起動する
- `install-host.sh`: ホストを Chrome に登録する。許可する拡張（`allowed_origins`）を、渡した ID の 1 つだけにする

## 使えるようにする

### 拡張だけで使う（chibi）

1. 親ディレクトリで `scripts/fetch-chibi-runtime.sh` を実行し、chibi-runtime を取る（`install.sh` を実行してあれば要らない）
2. Chrome で `chrome://extensions` を開き、右上の「デベロッパー モード」をオンにする
3. 「パッケージ化されていない拡張機能を読み込む」で `extension/` を選ぶ
4. ページの文を選んで右クリックし、「選んだ文を読み上げる」を選ぶ。初めての読み上げでモデル（約 10 MB）を取るので、ネットにつながった状態で試す

### Mac の speak / ask も使う

先に、親ディレクトリの `install.sh` で `ask` と `speak` を使える状態にしておきます。

1. 上の手順で拡張を読み込む
2. 表示された拡張の ID（32 文字）を渡して登録する。拡張のアイコンを押した画面にも、ID 入りのコマンドが出る

   ```sh
   ./install-host.sh <拡張の ID>
   ```

3. ツールバーの拡張のアイコンを押し、`ask` と `speak` に ✓ が付けば使えます。エンジンが「自動」なら、ここから読み上げは Irodori になります

登録は `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local_llm_tools.json` に書きます。ホストのパス（このリポジトリの場所）を書き込むので、リポジトリを移したら登録し直してください。消すときは `./install-host.sh --uninstall` です（消したあとは chibi で読み上げます）。

パッケージ化されていない拡張の ID は、読み込んだフォルダーの場所で決まります。別の場所から読み込み直したら、新しい ID で登録し直してください。

## zip を作る（手元用）

zip は配布していません。ふつうは、上の手順で clone したフォルダーから読み込みます。別の場所や別のパソコンに拡張だけを置きたいときは、自分で zip を作れます。

親ディレクトリで `scripts/package-extension.sh` を実行すると、chibi-runtime と LICENSE を入れた `dist/local-llm-tools-chrome-extension-<版>.zip` ができます。版は `manifest.json` の `version` です。zip から使うときは、展開したフォルダー（`manifest.json` が入っているもの）を「パッケージ化されていない拡張機能を読み込む」で選びます。chibi-runtime の取得は要りません。

新しい版にするときは、前と同じ場所のフォルダーの中身を新しいものに入れ替え、`chrome://extensions` で拡張の再読み込みボタンを押します。拡張の ID はフォルダーの場所で決まるので、別の場所から読み込むと別の拡張になり、設定、取得したモデル、受け口の登録が引き継がれません。

zip に入るのは拡張だけです。Mac の `speak` / `ask` も使うには、このリポジトリの `install.sh` と `install-host.sh` が要ります。

## やりとり

1 つのメッセージは「4 バイトの長さ（ネイティブのバイト順）+ UTF-8 の JSON」です（Native Messaging の決まり）。メッセージに `id` があれば、返事に同じ `id` を付けて返します。

| 送るもの | 返事 |
|---|---|
| `{"type": "ping"}` | `{"ok": true, "type": "pong", "protocol": 1, "tools": {"ask": {"path": "...", "ok": true}, "speak": {...}}}` |
| `{"type": "speak", "text": "...", "speed": 1.5, "voice": "声.wav"}` | `{"ok": true, "type": "speaking", "pid": 123}`。`speak` を走らせたらすぐ返し、読み上げが終わるのは待たない。前に走らせた読み上げがあれば止める。エンジンはいつも `--engine irodori` で渡す。`speed`（0.5〜2.0）は `--speed`、`voice` は `-r <声のフォルダー>/<voice>` にして渡す。どちらも省略か `null` / 空なら `speak` の設定に任せる |
| `{"type": "voices"}` | `{"ok": true, "type": "voices", "dir": "...", "voices": ["声.wav"], "speed_min": 0.5, "speed_max": 2.0}`。声のフォルダーの中の WAV（`.` で始まるものは除く） |
| `{"type": "stop"}` | `{"ok": true, "type": "stopped", "stopped": true}`。止める読み上げがなければ `stopped` は `false` |
| それ以外 | `{"ok": false, "error": "..."}` |

## 決まりごと

拡張（右クリック）:

- 選んだ文は、メニューを押したタブから `getSelection()` で読む。Chrome がメニューに渡す `selectionText` は改行が空白に変わっていて、句点のない見出しや箇条書きが 1 文につながるため。読めないとき（PDF、別のサイトの iframe など）は `selectionText` で読み上げる

拡張（chibi）:

- WebAssembly を動かすため、`manifest.json` の CSP（`extension_pages`）に `'wasm-unsafe-eval'` を入れる。外すと chibi は「Content Security Policy」のエラーで読み上げられない
- モデルは Hugging Face から取る。Hugging Face は拡張のオリジンにも CORS を許すので、`host_permissions` は要らない
- offscreen document は `AUDIO_PLAYBACK` と `WORKERS` で作る。`AUDIO_PLAYBACK` だけだと、音が 30 秒鳴らないと Chrome に閉じられ、初回のモデル取得の途中で切れることがあるため。閉じるのは offscreen.js が使われない時間を数えて合図したとき
- ホストは必須にしない。ホストが見つからない（`Specified native messaging host not found.` か `Access to the specified native messaging host is forbidden.`）ことはエラーとして扱わず、chibi に切り替える。ホストが返したエラー（`speak` の失敗など）は、chibi に切り替えず、エラーとして出す
- エンジンの既定は「自動」（`engine: "auto"`）。エンジンを保存していなければこれになり、ホストがあれば Irodori、なければ chibi で読み上げる

ホスト:

- ホストの標準出力にはメッセージ以外を書かない。ログは標準エラーに出す（Chrome を `--enable-logging=stderr` で起動すると見える）
- `ask` と `speak` は、このリポジトリの `bin/` にあるものを絶対パスで呼ぶ。Chrome から起動されたホストの PATH は `/usr/bin:/bin:/usr/sbin:/sbin` 程度しかないため
- 本文は新しいパイプで渡す。ホストの標準入力は Chrome とのやりとりに使っているので、子プロセスに継がせない
- 待たずに走らせる `speak` は別のセッション（プロセスグループ）で起動する。Chrome は返事を受け取るとホストを終わらせるので、巻き込まれないようにするため。PID は `~/.local/state/local-llm-tools/chrome-speak.pid` に置き、止めるときはプロセスグループごと SIGINT を送る（PID が別のプロセスに使い回されていたら触らない）
- 拡張から受け取る声は、声のフォルダーの一覧にある名前とだけ照らし合わせる。パスは受け取らないので、拡張からフォルダーの外のファイルは指せない
- ホストから Chrome へのメッセージは 1 つ 1 MiB まで。長い回答は分けて送る

## 動作確認

chibi は、ホストを登録していない Chrome（またはプロファイル）で確かめます。

1. 拡張のアイコンを押すと、いちばん上に「Mac の speak / ask にはつながっていません。読み上げは chibi（拡張だけで動く）で行います。」と出る（赤字にならない）。エンジンを「自動」のままにして「この設定で試す」を押すと、「chibi で読み上げています。」と出て読み上げる
2. エンジンを「Irodori」にして試すと、「Mac 側の受け口が見つからないので、chibi で読み上げています。」と出て読み上げる。「chibi」にし、声と速さを変えて試す
3. 長い文章を右クリックで読ませ、「読み上げを止める」で止まる
4. ネットを切り、拡張を再読み込みしてから読み上げる（キャッシュから読む）
5. 拡張の Service Worker の DevTools で `caches.open("chibi-runtime").then(c => c.keys())` を見ると、3 つのファイル（`chibi-tts-int4.gguf`、`chibi-yomi-int4.gguf`、`words.tsv`）がある

ホストは、Chrome を使わずに、ホストにメッセージを流して確かめられます。

```sh
python3 - <<'EOF'
import json, struct, subprocess
msg = json.dumps({"type": "ping", "id": 1}).encode()
out = subprocess.run(["host/llm_tools_host.py"], input=struct.pack("=I", len(msg)) + msg,
                     capture_output=True).stdout
print(json.loads(out[4:4 + struct.unpack("=I", out[:4])[0]]))
EOF
```

読み上げを音なしで確かめるときは、ホストを `LLM_SPEAK_PLAYER` に再生しないコマンドを入れた環境で起動します（親ディレクトリの CLAUDE.md の「動作確認」を参照）。

登録先を変えて `install-host.sh` を試すときは `NATIVE_HOSTS_DIR=$(mktemp -d) ./install-host.sh <ID>` とします。
