#!/usr/bin/env bash
# chibi-runtime（npm で配られている WebAssembly 版の chibi-tts）を取り、読み上げに使うファイルだけを置く。
# git には入れていないので、Chrome 拡張、speak --engine chibi、iOS のアプリを使う前に要る。npm は要らない。
#
#   scripts/fetch-chibi-runtime.sh              Chrome 拡張に置く（speak --engine chibi もここを読む。install.sh が呼ぶ）
#   scripts/fetch-chibi-runtime.sh ios          iOS のアプリに置く（ビルドの前に実行する）
#   scripts/fetch-chibi-runtime.sh --force ...  同じ版が置いてあっても取り直す
#
# 版を上げるときは VERSION と SHA256（npm が配る tgz の SHA-256）を書き換える。
# モデルの版は chibi-runtime の js/catalog.mjs が決めるので、ios/fetch-chibi-models.sh も合わせる。
set -euo pipefail

VERSION=0.3.0
SHA256=13c14086e2a1da019e430ce8d945de4c673246990604849d7343d54b78b85ff4

# 置くファイル。yomi は chibi-tts の読みに使う chibi-yomi。asr と llm は使わない
files=(
  LICENSE
  package.json
  js/tts.mjs js/yomi.mjs js/fetch.mjs js/load.mjs js/catalog.mjs js/frontend.js js/layer1.mjs
  dist/tts/web/simd/chibi_tts.js dist/tts/web/simd/chibi_tts_bg.wasm
  dist/tts/web/relaxed/chibi_tts.js dist/tts/web/relaxed/chibi_tts_bg.wasm
  dist/yomi/web/simd/chibi_yomi.js dist/yomi/web/simd/chibi_yomi_bg.wasm
  dist/yomi/web/relaxed/chibi_yomi.js dist/yomi/web/relaxed/chibi_yomi_bg.wasm
)

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
  sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

force=0
target=extension
for arg in "$@"; do
  case "$arg" in
    -h | --help) usage; exit 0 ;;
    --force) force=1 ;;
    extension | ios) target="$arg" ;;
    *) usage >&2; exit 2 ;;
  esac
done
case "$target" in
  extension) dest="$root_dir/chrome-extension/extension/vendor/chibi-runtime" ;;
  ios) dest="$root_dir/ios/LocalLLMTools/Chibi.bundle/vendor/chibi-runtime" ;;
esac

# 同じ版がそろって置いてあるか
placed() {
  local f
  for f in "${files[@]}"; do
    [ -f "$dest/$f" ] || return 1
  done
  grep -q "\"version\": *\"$VERSION\"" "$dest/package.json"
}

if [ "$force" -eq 0 ] && placed; then
  echo "chibi-runtime $VERSION はすでにあります: $dest"
  exit 0
fi

sha256() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1"
  else
    sha256sum "$1"
  fi | cut -d' ' -f1
}

work="$(mktemp -d)"
part="$dest.part"
trap 'rm -rf "$work" "$part"' EXIT

tgz="$work/chibi-runtime.tgz"
url="https://registry.npmjs.org/chibi-runtime/-/chibi-runtime-$VERSION.tgz"
if ! curl -fsSL --retry 3 -o "$tgz" "$url"; then
  echo "fetch-chibi-runtime.sh: 取得できません: $url" >&2
  exit 1
fi
got="$(sha256 "$tgz")"
if [ "$got" != "$SHA256" ]; then
  echo "fetch-chibi-runtime.sh: SHA-256 が違います: $got" >&2
  exit 1
fi
tar xzf "$tgz" -C "$work"

# 途中で止まっても半端なものが残らないよう、そろえてから置き換える
rm -rf "$part"
for f in "${files[@]}"; do
  mkdir -p "$part/$(dirname "$f")"
  cp "$work/package/$f" "$part/$f"
done
rm -rf "$dest"
mv "$part" "$dest"
echo "chibi-runtime $VERSION を置きました: $dest"
