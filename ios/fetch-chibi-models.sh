#!/bin/bash
# chibi の読み上げに使うモデル（chibi-tts と chibi-yomi の int4、英単語の読みの辞書。合わせて約 10 MB）を
# Hugging Face から取り、大きさと SHA-256 を確かめてから LocalLLMTools/Chibi.bundle/models/ に置く。
# アプリはこのフォルダーをそのまま同梱する。ビルドの前に一度実行する（置いてあれば取り直さない）。
# 版と SHA-256 は、scripts/fetch-chibi-runtime.sh が取る chibi-runtime の js/catalog.mjs に合わせている。
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
dest="$here/LocalLLMTools/Chibi.bundle/models"
mkdir -p "$dest"

# 置く名前 / URL / 大きさ / SHA-256
files=(
  "chibi-tts-int4.gguf https://huggingface.co/simulacra-inc/chibi-tts/resolve/f1d97065f3bd87586e2af41aef24e9acc8569c95/chibi-runtime/chibi-tts-int4.gguf 3100096 1679d028b8a70e3fe5838b1b96be94ec3f97dd375dfd7122b038b9cdd1004fe2"
  "chibi-yomi-int4.gguf https://huggingface.co/simulacra-inc/chibi-yomi/resolve/d76d99c3c193db5bdd3086cb1723e80fb70749fd/chibi-runtime/chibi-yomi-int4.gguf 6764960 a3257c28c7c8666c9918bcd59e9865098d94382af58bb515198816bade85a873"
  "words.tsv https://huggingface.co/simulacra-inc/chibi-yomi/resolve/d76d99c3c193db5bdd3086cb1723e80fb70749fd/words.tsv 193974 81fe65501b38d1428b8b23b721163d4cd80a2add9789f30fa1b66f799c0e5c3e"
)

for entry in "${files[@]}"; do
  read -r name url size sha <<<"$entry"
  path="$dest/$name"
  if [ -f "$path" ] && [ "$(shasum -a 256 "$path" | cut -d' ' -f1)" = "$sha" ]; then
    echo "$name はあります"
    continue
  fi
  curl -fsSL --retry 3 -o "$path.part" "$url"
  got_size=$(wc -c <"$path.part" | tr -d ' ')
  got_sha=$(shasum -a 256 "$path.part" | cut -d' ' -f1)
  if [ "$got_size" != "$size" ] || [ "$got_sha" != "$sha" ]; then
    rm -f "$path.part"
    echo "fetch-chibi-models.sh: $name の大きさか SHA-256 が違います（$got_size バイト、$got_sha）" >&2
    exit 1
  fi
  mv "$path.part" "$path"
  echo "$name を取りました"
done
