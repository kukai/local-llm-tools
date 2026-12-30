#!/usr/bin/env bash
# Chrome にネイティブホスト（host/llm_tools_host.py）を登録する（macOS 専用）。何度実行してもよい。
#
#   ./install-host.sh <拡張の ID>     登録する（allowed_origins をこの ID だけにする）
#   ./install-host.sh --uninstall    登録を消す
#
# 拡張の ID は chrome://extensions で「パッケージ化されていない拡張機能を読み込む」で
# extension/ を読み込んだあとに表示される 32 文字（a〜p）。
# 登録先は NATIVE_HOSTS_DIR で変えられる（既定は Google Chrome のユーザー単位の場所）。
set -euo pipefail

host_name="local_llm_tools"
root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
host_path="$root_dir/host/llm_tools_host.py"
hosts_dir="${NATIVE_HOSTS_DIR:-$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts}"
manifest="$hosts_dir/$host_name.json"

usage() {
  sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

if [ $# -ne 1 ]; then
  usage >&2
  exit 2
fi

case "$1" in
  -h | --help)
    usage
    exit 0
    ;;
  --uninstall)
    rm -f "$manifest"
    echo "登録を消しました: $manifest"
    exit 0
    ;;
esac

ext_id="$1"
if ! printf '%s' "$ext_id" | grep -Eq '^[a-p]{32}$'; then
  echo "拡張の ID ではありません（a〜p の 32 文字）: $ext_id" >&2
  exit 2
fi
if [ "$(uname -s)" != "Darwin" ]; then
  echo "macOS 専用です" >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 がありません。Xcode Command Line Tools（xcode-select --install）を入れてください" >&2
  exit 1
fi

chmod +x "$host_path"
mkdir -p "$hosts_dir"
# パスに引用符などが入っても壊れないよう、JSON は python3 で書く。
tmp="$(mktemp "$hosts_dir/.$host_name.XXXXXX")"
python3 - "$host_name" "$host_path" "$ext_id" >"$tmp" <<'PY'
import json, sys
name, path, ext_id = sys.argv[1:4]
json.dump({
    "name": name,
    "description": "local-llm-tools (ask / speak)",
    "path": path,
    "type": "stdio",
    "allowed_origins": [f"chrome-extension://{ext_id}/"],
}, sys.stdout, indent=2)
print()
PY
mv "$tmp" "$manifest"
echo "登録しました: $manifest"
echo "  ホスト: $host_path"
echo "  許可する拡張: chrome-extension://$ext_id/"
echo "Chrome で拡張のアイコンを押し、ask と speak に ✓ が付けば使えます"
