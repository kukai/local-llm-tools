#!/usr/bin/env bash
# ask、speak、listen を使えるようにする（macOS・Apple Silicon 向け）。何度実行してもよい。
#
#   ./install.sh            ~/.local/bin にリンクを置く
#   ./install.sh <dir>      リンクを置く場所を指定する
#
# やること:
#   1. 環境を確かめる（macOS、Apple Silicon、python3、fm、Ollama）
#   2. ask、speak、listen のシンボリックリンクを置く
#   3. 設定ファイル（~/.config/local-llm-tools/config）がなければ config.example から作る
#   4. chibi-runtime（Chrome 拡張と speak --engine chibi が使う WebAssembly）を取得する
#   5. speak の読み上げサーバーと chibi-tts 版をビルドする（Swift がなければ飛ばす。speak は say で読み上げる）
#      chibi-tts 版は、JIT を使えるよう allow-jit を付けて署名し直す
#      listen の文字起こしをビルドする（macOS 26 以降。それより前なら飛ばす）
#   6. リンクを置いた場所が PATH に入っているかを確かめ、入っていなければ足し方を表示する
#      （.zshrc などは書き換えない）
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bin_dir="${1:-$HOME/.local/bin}"

ok() { printf '  ✓ %s\n' "$1"; }
warn() { printf '  ! %s\n' "$1"; }

echo "環境を確かめます"
if [ "$(uname -s)" != "Darwin" ]; then
  warn "macOS ではありません。ask は Ollama で動きますが、fm、speak、listen は使えません"
elif [ "$(uname -m)" != "arm64" ]; then
  warn "Apple Silicon ではありません。fm と speak の読み上げサーバーは使えない可能性があります"
else
  ok "macOS（Apple Silicon）"
fi
if ! command -v python3 >/dev/null 2>&1; then
  if [ "$(uname -s)" = "Darwin" ]; then
    echo "python3 がありません。Xcode Command Line Tools（xcode-select --install）を入れてから、もう一度実行してください" >&2
  else
    echo "python3 がありません。python3 を入れてから、もう一度実行してください" >&2
  fi
  exit 1
fi
ok "python3（$(python3 -c 'import sys; print(".".join(map(str, sys.version_info[:3])))')）"
if command -v fm >/dev/null 2>&1; then
  ok "fm（ask の既定の LLM）"
else
  warn "fm がありません。ask で Ollama を使うには、Ollama を入れて設定ファイル（~/.config/local-llm-tools/config）の LLM_OLLAMA_MODEL を設定してください"
fi
if command -v ollama >/dev/null 2>&1; then
  ok "ollama（-b ollama で使える）"
fi

echo "コマンドのリンクを置きます: $bin_dir"
mkdir -p "$bin_dir"
for name in ask speak listen; do
  target="$root_dir/bin/$name"
  link="$bin_dir/$name"
  if [ -L "$link" ] || [ ! -e "$link" ]; then
    ln -sfn "$target" "$link"
    ok "$link → $target"
  else
    warn "$link はリンクではないファイルなので、置き換えませんでした。中身を確かめて、要らなければ消してからもう一度実行してください"
  fi
done
# 以前の llm（ask に統合した）のリンクが残っていれば消す
if [ -L "$bin_dir/llm" ] && [ "$(readlink "$bin_dir/llm")" = "$root_dir/bin/llm" ]; then
  rm "$bin_dir/llm"
  ok "古い llm のリンクを消しました（ask -1 で同じことができます）"
fi

echo "設定ファイル"
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/local-llm-tools"
config_file="$config_dir/config"
if [ -f "$config_file" ]; then
  ok "$config_file はすでにあります（変更しません）"
elif [ -f "$root_dir/config.local" ]; then
  # 以前の置き場所。動きはするので、自分では動かさず、移し方を表示する
  warn "設定が以前の置き場所（$root_dir/config.local）にあります。次のコマンドで新しい場所に移せます"
  printf '\n    mkdir -p "%s" && mv "%s" "%s"\n\n' "$config_dir" "$root_dir/config.local" "$config_file"
else
  mkdir -p "$config_dir"
  cp "$root_dir/config.example" "$config_file"
  ok "$config_file を作りました（必要なら編集してください）"
fi

echo "chibi-runtime（Chrome 拡張と speak --engine chibi が使う）"
if fetched="$("$root_dir/scripts/fetch-chibi-runtime.sh")"; then
  ok "$fetched"
else
  warn "取得できませんでした。Chrome 拡張の chibi は動かず、speak --engine chibi は say で読み上げます（ネットにつながる状態で、もう一度実行してください）"
fi

echo "speak の読み上げサーバー"
if [ "$(uname -s)" != "Darwin" ]; then
  warn "macOS ではないので飛ばしました。speak は使えません"
elif command -v swift >/dev/null 2>&1; then
  if swift build -c release --package-path "$root_dir/tts/coreml" >/dev/null; then
    ok "ビルドしました（初めて読み上げるときに、モデル約 1.5 GB をダウンロードします）"
  else
    warn "ビルドに失敗しました。speak は say で読み上げます（swift build -c release --package-path $root_dir/tts/coreml で詳細を確認できます）"
  fi
else
  warn "Swift（Xcode）がないので飛ばしました。speak は say で読み上げます"
fi

echo "speak の chibi-tts 版（speak --engine chibi）"
chibi_pkg="$root_dir/tts/chibi"
if [ "$(uname -s)" != "Darwin" ]; then
  warn "macOS ではないので飛ばしました。speak は使えません"
elif command -v swift >/dev/null 2>&1; then
  # ビルドするたびに署名が付け直されるので、そのつど allow-jit を付けて署名し直す（付けないと 30 倍ほど遅い）
  if swift build -c release --package-path "$chibi_pkg" >/dev/null &&
     codesign -f -s - --entitlements "$chibi_pkg/chibi-speak.entitlements" "$chibi_pkg/.build/release/chibi-speak" 2>/dev/null; then
    ok "ビルドしました（初めて読み上げるときに、モデル約 10 MB をダウンロードします）"
  else
    warn "ビルドか署名に失敗しました。speak --engine chibi は say で読み上げます（README の「chibi で読み上げる」）"
  fi
else
  warn "Swift（Xcode）がないので飛ばしました。speak --engine chibi は say で読み上げます"
fi

echo "listen の文字起こし"
# sw_vers は macOS にしかない。set -e と pipefail のもとでは、ないだけで止まるので、macOS のときだけ呼ぶ
macos_major=0
if [ "$(uname -s)" = "Darwin" ]; then
  macos_major="$(sw_vers -productVersion | cut -d. -f1)"
fi
if [ "$macos_major" -lt 26 ]; then
  warn "macOS 26 以降ではないので飛ばしました。listen は使えません"
elif ! command -v swift >/dev/null 2>&1; then
  warn "Swift（Xcode）がないので飛ばしました。listen は使えません"
elif swift build -c release --package-path "$root_dir/stt" >/dev/null; then
  ok "ビルドしました（初めて使う言語は、文字起こしのときにモデルを取得します）"
else
  warn "ビルドに失敗しました（swift build -c release --package-path $root_dir/stt で詳細を確認できます）"
fi

echo "PATH"
case ":$PATH:" in
  *":$bin_dir:"*)
    ok "$bin_dir は PATH に入っています。置いたコマンドをそのまま使えます"
    ;;
  *)
    warn "$bin_dir が PATH に入っていません。~/.zshrc に次の 1 行を足して、新しいターミナルを開いてください"
    shown="$bin_dir"
    case "$bin_dir" in "$HOME"/*) shown="\$HOME${bin_dir#"$HOME"}" ;; esac
    printf '\n    export PATH="%s:$PATH"\n\n' "$shown"
    ;;
esac
echo "zsh で ? や * を含む質問をするなら、~/.zshrc に alias ask='noglob ask' を足すと便利です"
