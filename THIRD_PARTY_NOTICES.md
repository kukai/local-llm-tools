# 第三者の権利表示

このリポジトリの自分のコードは MIT License です（[LICENSE](LICENSE)）。ここには、同梱する、ビルドで取り込む、または実行時に取得する第三者のものをまとめます。それぞれの条件は、このリポジトリのライセンスでは変わりません。

| 対象 | 使う場所 | 入り方 | ライセンス |
| --- | --- | --- | --- |
| [chibi-runtime](https://github.com/simulacra-inc/chibi-runtime) 0.3.0 | `speak --engine chibi`、Chrome 拡張、iOS | npm の配布物の一部を、書き換えずに使う。拡張と iOS アプリに入る | Apache-2.0 |
| [chibi-tts](https://huggingface.co/simulacra-inc/chibi-tts) と [chibi-yomi](https://huggingface.co/simulacra-inc/chibi-yomi) のモデル、`words.tsv` | 同上 | git には入れない。Mac と拡張は実行時に取得し、iOS はビルドの前に取得してアプリに入れる | Apache-2.0。`words.tsv` は下の辞書の表示も付ける |
| [irodori-tts-coreml](https://github.com/Corvelis/irodori-tts-coreml) | `speak`（Irodori）、iOS | Swift Package としてビルド時に取得する。git には入れない | Apache-2.0。上流に由来する部分は MIT など |
| [Irodori-TTS v5 Small MF の Core ML 版](https://huggingface.co/AILogDev/Irodori-TTS-v5-Small-MF-CoreML) の重み | 同上 | 実行時に取得する。git にもアプリにも入れない | MIT と Apache-2.0。元のモデルの利用条件も守る |

ビルドしたものや取得したものを自分で配るときは、このファイルと `LICENSE` に加えて、上流のライセンスと NOTICE も付けてください。

## chibi-runtime

Copyright 2026 Sakasegawa. Apache License 2.0。ライセンスの全文は、chibi-runtime に入っている `LICENSE` にあります（[Apache のサイト](https://www.apache.org/licenses/LICENSE-2.0)でも読めます）。chibi-runtime を配るときは、この `LICENSE` も一緒に入れてください。

使うのは、chibi-tts と chibi-yomi の JavaScript と WebAssembly だけです。WebAssembly には、次の Rust のライブラリがコンパイルされて入っています。

- serde / serde_core / serde_json、itoa、wasm-bindgen、Rust の標準ライブラリ（hashbrown と dlmalloc を含む）: MIT または Apache-2.0。ここでは Apache-2.0 で使います
- memchr: Unlicense または MIT。Copyright (c) 2015 Andrew Gallant
- zmij: MIT（配布物の `LICENSE-MIT` に著作権者の記載はありません）

## chibi-tts と chibi-yomi のモデル

重みは Apache License 2.0 です。固定している版は次のとおりです。

- chibi-tts: `f1d97065f3bd87586e2af41aef24e9acc8569c95`。コードは [tiny-voca](https://github.com/n4ze3m/tiny-voca)（Apache-2.0、Muhammed Nazeem）をもとにしています。学習に使った声は、すべて Aratako の [Irodori-TTS v4.1-Small](https://huggingface.co/Aratako/Irodori-TTS-v4.1-Small)（MIT）で作ったものです
- chibi-yomi: `d76d99c3c193db5bdd3086cb1723e80fb70749fd`。学習に、日本語版 Wikipedia の文（CC BY-SA 4.0）と、[Haqumei](https://github.com/o24s/haqumei) 0.12.4（Apache-2.0）で付けた読みとアクセントを使っています

## words.tsv（英単語の読みの辞書）

chibi-yomi の `words.tsv` は、上流が Apache License 2.0 で配っています。読みは、LLM が書いた文から取ったもの、Haqumei 0.12.4 で付けたもの、手で直したものが混ざっています（[作り方](https://github.com/simulacra-inc/chibi-yomi/blob/main/src/chibi_yomi/prepare/english.py)）。

Haqumei は、辞書にある単語は辞書で読み、ない単語は [Kanalizer](https://github.com/VOICEVOX/kanalizer)（MIT、Copyright (c) 2025 VOICEVOX、Copyright (c) 2026 o24s）で読みます。その辞書は [pyopenjtalk-plus](https://github.com/tsukumijima/pyopenjtalk-plus) の辞書を直したもので、NAIST-jdic、UniDic、Open JTalk に由来します。`words.tsv` にはこの辞書と同じ読みの単語が含まれるので、辞書の表示を載せます。

```
Copyright (c) 2009, Nara Institute of Science and Technology, Japan.

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

Redistributions of source code must retain the above copyright notice,
this list of conditions and the following disclaimer.
Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.
Neither the name of the Nara Institute of Science and Technology
(NAIST) nor the names of its contributors may be used to endorse or
promote products derived from this software without specific prior
written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR
CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Copyright (c) 2011-2017, The UniDic Consortium
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

 * Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the
   distribution.

 * Neither the name of the UniDic Consortium nor the names of its
   contributors may be used to endorse or promote products derived
   from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

/* ----------------------------------------------------------------- */
/*           The Japanese TTS System "Open JTalk"                    */
/*           developed by HTS Working Group                          */
/*           http://open-jtalk.sourceforge.net/                      */
/* ----------------------------------------------------------------- */
/*                                                                   */
/*  Copyright (c) 2008-2016  Nagoya Institute of Technology          */
/*                           Department of Computer Science          */
/*                                                                   */
/* All rights reserved.                                              */
/*                                                                   */
/* Redistribution and use in source and binary forms, with or        */
/* without modification, are permitted provided that the following   */
/* conditions are met:                                               */
/*                                                                   */
/* - Redistributions of source code must retain the above copyright  */
/*   notice, this list of conditions and the following disclaimer.   */
/* - Redistributions in binary form must reproduce the above         */
/*   copyright notice, this list of conditions and the following     */
/*   disclaimer in the documentation and/or other materials provided */
/*   with the distribution.                                          */
/* - Neither the name of the HTS working group nor the names of its  */
/*   contributors may be used to endorse or promote products derived */
/*   from this software without specific prior written permission.   */
/*                                                                   */
/* THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND            */
/* CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,       */
/* INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF          */
/* MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE          */
/* DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS */
/* BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,          */
/* EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED   */
/* TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,     */
/* DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON */
/* ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,   */
/* OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY    */
/* OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE           */
/* POSSIBILITY OF SUCH DAMAGE.                                       */
/* ----------------------------------------------------------------- */
```

## irodori-tts-coreml

Corvelis による、Irodori-TTS のコミュニティ版の Core ML 移植です。Aratako や Apple の公式のものではありません。コードは、上流に由来する部分を除いて Apache License 2.0 です。

- `speak`: [`9da5f80`](https://github.com/Corvelis/irodori-tts-coreml/tree/9da5f80878d289fc3539f13ea0bc9922ff257b1b)（[NOTICE](https://github.com/Corvelis/irodori-tts-coreml/blob/9da5f80878d289fc3539f13ea0bc9922ff257b1b/NOTICE)、[THIRD_PARTY_NOTICES.md](https://github.com/Corvelis/irodori-tts-coreml/blob/9da5f80878d289fc3539f13ea0bc9922ff257b1b/THIRD_PARTY_NOTICES.md)）
- iOS: [`398f4c1`](https://github.com/Corvelis/irodori-tts-coreml/tree/398f4c191b171a9b6b0b4554cae78f8fe5ec65c9)（[NOTICE](https://github.com/Corvelis/irodori-tts-coreml/blob/398f4c191b171a9b6b0b4554cae78f8fe5ec65c9/NOTICE)、[THIRD_PARTY_NOTICES.md](https://github.com/Corvelis/irodori-tts-coreml/blob/398f4c191b171a9b6b0b4554cae78f8fe5ec65c9/THIRD_PARTY_NOTICES.md)）。この版は DeNA の PDD2 モデルにも対応していますが、このリポジトリのアプリは取得しません

## Irodori-TTS の重み

`speak` と iOS は、[AILogDev/Irodori-TTS-v5-Small-MF-CoreML](https://huggingface.co/AILogDev/Irodori-TTS-v5-Small-MF-CoreML) `v0.1.0` の INT8 版を取得します。元のモデルは [Aratako/Irodori-TTS-v5-Small-MF](https://huggingface.co/Aratako/Irodori-TTS-v5-Small-MF)（`add78d8687cf8b99808ca79adf2212e1c3ee2aa6`）です。

| 部品 | 権利者 | ライセンス |
| --- | --- | --- |
| Irodori-TTS v5 Small MF、Semantic-DACVAE-Japanese-32dim | Copyright (c) 2026 Aratako | MIT |
| ModernBERT Japanese（`sbintuitions/modernbert-ja-310m`） | Copyright (c) 2025 SB Intuitions | MIT |
| DACVAE | Copyright (c) Meta Platforms, Inc. and affiliates. | Apache-2.0（重みも Apache-2.0 だと [Meta が回答](https://huggingface.co/facebook/dacvae-watermarked/discussions/1)） |
| Descript Audio Codec | Copyright (c) 2023-present, Descript | MIT |

### 利用条件

元のモデルの[モデルカード](https://huggingface.co/Aratako/Irodori-TTS-v5-Small-MF#ethical-restrictions)は、MIT に加えて次の条件を挙げています（要約。正確な文は原文を見てください）。`speak` と iOS アプリで Irodori を使うときは、これに従ってください。

- 本人のはっきりした同意なしに、特定の個人（声優、著名人、公人など）の声を複製したり、なりすましたりしない。参照音声（`speak -r`、`LLM_SPEAK_REF_WAV`、iOS の参照音声）にも当てはまります
- 人をだます、または誤った情報を広めるための音声やディープフェイクを作らない
- 参照音声なしで作った声が実在の人に似ることがあっても、偶然によるもの
- 開発者は誤用の責任を負わない。作った音声の使い方が法律に合うかは、使う人が責任を持つ

## MIT License

上で MIT と書いた第三者のものの許諾文です。著作権者は、それぞれの項目に書いたとおりです。

```
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
