"""speak の読み上げクライアント。標準ライブラリだけで動く。

標準入力のテキストを読み上げサーバー（tts/coreml の irodori-coreml-server）に送り、
まとまりごとに返ってくる WAV を順に再生する。サーバーが動いていなければ起動し、
モデルの読み込みを待つ。設定は bin/speak から環境変数で受け取る。
"""
from __future__ import annotations

import fcntl
import json
import os
import shlex
import socket
import subprocess
import sys
import time
import wave
from pathlib import Path

# モデルの読み込み（約 15 秒）と、初回のモデル取得（約 1.5 GB）に余裕を持たせる
STARTUP_TIMEOUT_S = 600
SERVER = Path(__file__).parent / "coreml" / ".build" / "release" / "irodori-coreml-server"


def env(name: str, default: str = "") -> str:
    return os.environ.get(name, "") or default


def connect(sock_path: Path) -> socket.socket | None:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(str(sock_path))
        return s
    except OSError:
        s.close()
        return None


def start_server(sock_path: Path, log_path: Path) -> subprocess.Popen:
    """読み上げサーバー（tts/coreml、Swift）を起動する。"""
    if not SERVER.exists():
        sys.exit("speak: 読み上げサーバーがビルドされていません"
                 f"（swift build -c release --package-path {SERVER.parents[2]}）")
    model_dir = Path(env("LLM_SPEAK_COREML_DIR", "~/Library/Caches/irodori-tts-coreml")).expanduser()
    cmd = [
        str(SERVER),
        "--socket", str(sock_path),
        "--model-dir", str(model_dir),
        "--idle-min", env("LLM_SPEAK_IDLE_MIN", "10"),
        "--ref-wav", env("LLM_SPEAK_REF_WAV"),
    ]
    with open(log_path, "a") as log:
        # speak が終わってもサーバーは残す（keep_alive）。端末の Ctrl-C も届かないようにする
        return subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                                start_new_session=True)


def open_connection(sock_path: Path, log_path: Path) -> socket.socket:
    conn = connect(sock_path)
    if conn:
        return conn
    # サーバーはモデルを読み込んでからソケットを開くので、その間に別の speak が来ると
    # サーバーが 2 つ起動してしまう。起動するのは 1 つの speak だけにし、他は待たせる
    with open(sock_path.with_suffix(".lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        conn = connect(sock_path)
        if conn:
            return conn
        print("speak: 読み上げモデルを読み込んでいます…", file=sys.stderr, flush=True)
        proc = start_server(sock_path, log_path)
        deadline = time.monotonic() + STARTUP_TIMEOUT_S
        while time.monotonic() < deadline:
            time.sleep(0.5)
            conn = connect(sock_path)
            if conn:
                return conn
            if proc.poll() is not None:  # 起動に失敗して終了した（ネットワークがない、など）
                sys.exit(f"speak: 読み上げサーバーが起動できませんでした（ログ: {log_path}）")
    sys.exit(f"speak: 読み上げサーバーが起動しませんでした（ログ: {log_path}）")


def main() -> int:
    text = sys.stdin.read()
    if not text.strip():
        print("speak: テキストが空です", file=sys.stderr)
        return 2
    state_dir = Path(env("XDG_STATE_HOME", str(Path.home() / ".local" / "state"))) / "local-llm-tools"
    state_dir.mkdir(parents=True, exist_ok=True)
    sock_path = state_dir / "speak.sock"
    log_path = state_dir / "speak-server.log"

    # 速さは毎回送るので、設定を変えてもサーバーを起動し直さずに反映される
    request = {"text": text, "speed": float(env("LLM_SPEAK_SPEED", "1.25"))}
    if env("SPEAK_REF_WAV"):  # -r で指定された参照音声（config の既定より優先）
        request["ref_wav"] = str(Path(env("SPEAK_REF_WAV")).expanduser().resolve())

    output = Path(env("SPEAK_OUTPUT")) if env("SPEAK_OUTPUT") else None  # -o で指定した保存先
    play = env("SPEAK_NO_PLAY") != "1"  # --no-play なら再生しない

    with open_connection(sock_path, log_path) as conn:
        return play_reply(conn, request, play, output)


def play_reply(conn: socket.socket, request: dict, play: bool, output: Path | None) -> int:
    """リクエストを送り、返ってくる WAV を順に再生する（output があれば 1 つの WAV に保存する）。"""
    conn.sendall((json.dumps(request, ensure_ascii=False) + "\n").encode("utf-8"))
    kept: list[Path] = []  # 保存するために、再生後も消さずに取っておく WAV
    try:
        for line in conn.makefile("r", encoding="utf-8"):
            msg = json.loads(line)
            if "error" in msg:
                print(f"speak: {msg['error']}", file=sys.stderr)
                return 1
            if msg.get("done"):
                if output is not None:
                    save_wav(kept, output)
                return 0
            wav = Path(msg["wav"])
            if play:
                # 再生している間に、サーバーは次のまとまりを生成している
                subprocess.run([*shlex.split(env("LLM_SPEAK_PLAYER", "afplay")), str(wav)],
                               check=False)
            if output is not None:
                kept.append(wav)
            else:
                wav.unlink(missing_ok=True)
        print("speak: サーバーとの接続が途中で切れました", file=sys.stderr)
        return 1
    finally:
        for wav in kept:
            wav.unlink(missing_ok=True)


def save_wav(parts: list[Path], output: Path) -> None:
    """まとまりごとの WAV をつなげて 1 つの WAV にする。一時ファイルに書いてから置き換える。"""
    if not parts:
        print("speak: 保存する音声がありませんでした", file=sys.stderr)
        return
    tmp = output.with_name(f".{output.name}.tmp")
    try:
        with wave.open(str(tmp), "wb") as out:
            for i, part in enumerate(parts):
                with wave.open(str(part), "rb") as src:
                    if i == 0:
                        out.setparams(src.getparams())
                    out.writeframes(src.readframes(src.getnframes()))
        os.replace(tmp, output)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise
    print(f"speak: 保存しました: {output}", file=sys.stderr)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
