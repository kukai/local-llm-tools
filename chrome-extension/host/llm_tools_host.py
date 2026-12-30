#!/usr/bin/env python3
"""Chrome 拡張から ask と speak を呼ぶためのネイティブホスト（Native Messaging）。

Chrome はこのスクリプトを起動し、標準入力と標準出力でメッセージをやりとりする。
1 つのメッセージは「4 バイトの長さ（ネイティブのバイト順）+ UTF-8 の JSON」。
標準出力にはメッセージ以外を書かない（書くと Chrome との通信が壊れる）。ログは標準エラーへ。

ask と speak は、このリポジトリの bin/ にあるものを絶対パスで呼ぶ（Chrome から起動されると
PATH が最小限になるため）。本文を渡すときは新しいパイプを使う。このプロセスの標準入力は
Chrome とのやりとりに使っているので、子プロセスにそのまま継がせてはいけない。

Python 3 の標準ライブラリだけで書く（macOS 標準の Python 3.9 でも動かす）。
"""

import json
import os
import signal
import struct
import subprocess
import sys
from pathlib import Path

PROTOCOL_VERSION = 1
# Chrome からホストへのメッセージは最大 64 MiB、ホストから Chrome へは最大 1 MiB。
MAX_INCOMING = 64 * 1024 * 1024
MAX_OUTGOING = 1024 * 1024

ROOT = Path(__file__).resolve().parent.parent.parent  # local-llm-tools/
TOOLS = {"ask": ROOT / "bin" / "ask", "speak": ROOT / "bin" / "speak"}
# 待たずに走らせた speak の標準エラーの行き先（失敗の理由を後から見るため）
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state") / "local-llm-tools"
SPEAK_LOG = STATE_DIR / "chrome-host.log"
# 拡張から選べる声（参照音声の WAV）を置くフォルダー。拡張からはこの中のファイル名だけを受け付ける
VOICES_DIR = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "local-llm-tools" / "voices"
# 拡張から指定できる速さの範囲
SPEED_MIN, SPEED_MAX = 0.5, 2.0
# 走らせた speak の PID。次の読み上げや「止める」で、前の読み上げを止めるのに使う
SPEAK_PID = STATE_DIR / "chrome-speak.pid"


class ProtocolError(Exception):
    pass


def log(message):
    print(f"llm_tools_host: {message}", file=sys.stderr, flush=True)


def read_message(stream):
    """メッセージを 1 つ読む。Chrome が閉じたら None を返す。"""
    header = stream.read(4)
    if not header:
        return None
    if len(header) < 4:
        raise ProtocolError("メッセージの長さが途中で切れました")
    (length,) = struct.unpack("=I", header)
    if length > MAX_INCOMING:
        raise ProtocolError(f"メッセージが大きすぎます（{length} バイト）")
    body = stream.read(length)
    if len(body) < length:
        raise ProtocolError("メッセージの本文が途中で切れました")
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as e:
        raise ProtocolError(f"JSON として読めません: {e}") from None


def write_message(stream, message):
    body = json.dumps(message, ensure_ascii=False).encode("utf-8")
    if len(body) > MAX_OUTGOING:
        raise ProtocolError(f"返すメッセージが大きすぎます（{len(body)} バイト）")
    stream.write(struct.pack("=I", len(body)))
    stream.write(body)
    stream.flush()


def tool_status():
    return {name: {"path": str(path), "ok": tool_ok(name)} for name, path in TOOLS.items()}


def tool_ok(name):
    path = TOOLS[name]
    return path.is_file() and os.access(path, os.X_OK)


def stop_speak():
    """前に走らせた speak を止める。止めたら True。

    speak は別のセッションで走らせているので、プロセスグループごと SIGINT を送ると
    （端末で Ctrl-C を押したのと同じ）、speak_client と再生中のプレーヤーも止まる。読み上げサーバーは自分のセッションで
    動いているので巻き込まない。PID が別のプロセスに使い回されていたら触らない。
    """
    try:
        pid = int(SPEAK_PID.read_text().strip())
    except (OSError, ValueError):
        return False
    SPEAK_PID.unlink(missing_ok=True)
    try:
        if os.getpgid(pid) != pid:
            return False
        command = subprocess.run(["/bin/ps", "-o", "command=", "-p", str(pid)],
                                 stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
        if str(TOOLS["speak"]) not in command:
            return False
        os.killpg(pid, signal.SIGINT)
    except (ProcessLookupError, PermissionError):
        return False
    return True


def list_voices():
    if not VOICES_DIR.is_dir():
        return []
    return sorted(p.name for p in VOICES_DIR.iterdir()
                  if p.suffix.lower() == ".wav" and p.is_file() and not p.name.startswith("."))


def voice_path(name):
    """拡張から受け取った声の名前を、声のフォルダーの中の WAV のパスにする。使えなければ None。

    一覧にある名前とだけ照らし合わせるので、「../」などでフォルダーの外は指せない。
    """
    if not isinstance(name, str) or name not in list_voices():
        return None
    return VOICES_DIR / name


def speak_args(message):
    """読み上げのメッセージの speed と voice を speak の引数にする。省略したものは speak の設定に任せる。

    拡張がホストに読み上げを頼むのは Irodori のときだけ（chibi は拡張の中で読み上げる）なので、
    エンジンは必ず渡す。渡さないと、設定ファイルや環境変数の LLM_SPEAK_ENGINE が使われてしまう。
    """
    args = ["--engine", "irodori"]
    speed = message.get("speed")
    if speed is not None:
        if isinstance(speed, bool) or not isinstance(speed, (int, float)) \
                or not SPEED_MIN <= speed <= SPEED_MAX:
            raise ValueError(f"速さは {SPEED_MIN} から {SPEED_MAX} の数にしてください: {speed!r}")
        args += ["--speed", f"{speed:.2f}"]
    voice = message.get("voice")
    if voice:
        path = voice_path(voice)
        if path is None:
            raise ValueError(f"声が見つかりません: {voice!r}（{VOICES_DIR} の中の WAV を選んでください）")
        args += ["-r", str(path)]
    return args


def start_speak(text, args=()):
    """speak を待たずに走らせ、本文を新しいパイプで渡す。

    読み上げは終わるまで戻らないので待たない。Chrome は返事を受け取るとこのホストを
    終わらせるため、speak は別のセッション（プロセスグループ）で走らせて巻き込まれないようにする。
    標準出力は Chrome とのやりとりに使っているので、子プロセスには継がせない。
    """
    stop_speak()
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(SPEAK_LOG, "ab") as log_file:
        proc = subprocess.Popen(
            [str(TOOLS["speak"]), *args],
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            stderr=log_file,
            start_new_session=True,
        )
    SPEAK_PID.write_text(f"{proc.pid}\n")
    try:
        proc.stdin.write(text.encode("utf-8"))
    finally:
        proc.stdin.close()
    return proc.pid


def handle(message):
    if not isinstance(message, dict):
        return {"ok": False, "error": "メッセージは JSON のオブジェクトにしてください"}
    kind = message.get("type")
    if kind == "ping":
        return {"ok": True, "type": "pong", "protocol": PROTOCOL_VERSION, "tools": tool_status()}
    if kind == "speak":
        text = message.get("text")
        if not isinstance(text, str) or not text.strip():
            return {"ok": False, "error": "読み上げる文がありません"}
        if not tool_ok("speak"):
            return {"ok": False, "error": f"speak を実行できません: {TOOLS['speak']}"}
        try:
            args = speak_args(message)
        except ValueError as e:
            return {"ok": False, "error": str(e)}
        try:
            pid = start_speak(text, args)
        except OSError as e:
            return {"ok": False, "error": f"speak を起動できません: {e}"}
        return {"ok": True, "type": "speaking", "pid": pid}
    if kind == "voices":
        return {"ok": True, "type": "voices", "dir": str(VOICES_DIR), "voices": list_voices(),
                "speed_min": SPEED_MIN, "speed_max": SPEED_MAX}
    if kind == "stop":
        return {"ok": True, "type": "stopped", "stopped": stop_speak()}
    return {"ok": False, "error": f"知らない種類のメッセージです: {kind!r}"}


def main():
    stdin = sys.stdin.buffer
    stdout = sys.stdout.buffer
    while True:
        try:
            message = read_message(stdin)
        except ProtocolError as e:
            log(str(e))
            return 1
        if message is None:
            return 0
        reply = handle(message)
        if isinstance(message, dict) and "id" in message:
            reply["id"] = message["id"]
        write_message(stdout, reply)


if __name__ == "__main__":
    sys.exit(main())
