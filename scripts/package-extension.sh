#!/usr/bin/env bash
# Chrome 拡張の zip を作る。chibi-runtime と、このリポジトリの LICENSE も入れる。
#
#   scripts/package-extension.sh        dist/local-llm-tools-chrome-extension-<版>.zip を作る
#
# 版は manifest.json の version。chibi-runtime は毎回取り直し、SHA-256 を確かめたものを入れる。
# 拡張のファイルは git で管理しているものだけを入れる（.DS_Store などを混ぜない）。
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ext_dir="$root_dir/chrome-extension/extension"

if [ $# -ne 0 ]; then
  sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
if [ ! -f "$root_dir/LICENSE" ]; then
  echo "package-extension.sh: $root_dir/LICENSE がありません。LICENSE のない zip は作りません" >&2
  exit 1
fi

version="$(sed -n 's/^ *"version": *"\([0-9.]*\)".*/\1/p' "$ext_dir/manifest.json")"
if [ -z "$version" ]; then
  echo "package-extension.sh: manifest.json の version を読めません" >&2
  exit 1
fi
if [ -n "$(git -C "$root_dir" status --porcelain -- chrome-extension/extension LICENSE THIRD_PARTY_NOTICES.md)" ]; then
  echo "package-extension.sh: コミットしていない変更があります。今のファイルの内容で作ります" >&2
fi

"$root_dir/scripts/fetch-chibi-runtime.sh" --force extension

name="local-llm-tools-chrome-extension"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# フォルダー名に版を入れない。拡張の ID はフォルダーの場所で決まるので、新しい版を同じ場所に置けるようにする
stage="$work/$name"
mkdir -p "$stage/vendor"
git -C "$ext_dir" ls-files -z | while IFS= read -r -d '' f; do
  mkdir -p "$stage/$(dirname "$f")"
  cp "$ext_dir/$f" "$stage/$f"
done
cp -R "$ext_dir/vendor/chibi-runtime" "$stage/vendor/"
cp "$root_dir/LICENSE" "$stage/"
# 第三者の権利表示があれば一緒に入れる
if [ -f "$root_dir/THIRD_PARTY_NOTICES.md" ]; then
  cp "$root_dir/THIRD_PARTY_NOTICES.md" "$stage/"
fi

mkdir -p "$root_dir/dist"
zip_path="$root_dir/dist/$name-$version.zip"
rm -f "$zip_path"
(cd "$work" && zip -qrX "$zip_path" "$name")
echo "$zip_path"
