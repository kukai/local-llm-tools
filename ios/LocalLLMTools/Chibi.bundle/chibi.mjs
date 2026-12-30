// アプリの見えない WKWebView の中で chibi-tts（chibi-runtime の WebAssembly）を動かし、文章を音にする。
// 呼ぶのは Swift の ChibiEngine（callAsyncJavaScript）。音は鳴らさず、サンプルを Swift に返して、アプリ側で鳴らす。
// モデルはアプリに同梱したもの（models/）を読む。ネットにはつながない。
import { limitPeak, load } from "./vendor/chibi-runtime/js/tts.mjs";
import { load as loadReader } from "./vendor/chibi-runtime/js/yomi.mjs";
import { finished, sentences } from "./vendor/chibi-runtime/js/frontend.js";

let speaker = null; // 読み込み中か読み込んだ Speaker の Promise。失敗したら次に読み込み直す

async function bytes(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`${path} を読めません（${response.status}）`);
  return new Uint8Array(await response.arrayBuffer());
}

// 同梱のファイルを渡すので、chibi-runtime は Hugging Face にも Cache Storage にも触らない。
// 大きさと SHA-256 は、fetch-chibi-models.sh で取ったときに確かめている。
function ready() {
  speaker ??= (async () => {
    const [yomiModel, words, ttsModel] = await Promise.all([
      bytes("models/chibi-yomi-int4.gguf"),
      bytes("models/words.tsv").then((b) => new TextDecoder().decode(b)),
      bytes("models/chibi-tts-int4.gguf"),
    ]);
    const reader = await loadReader(yomiModel, { words });
    return load(ttsModel, { reader });
  })().catch((error) => {
    speaker = null;
    throw new Error(`chibi のモデルを用意できません: ${error?.message ?? error}`);
  });
  return speaker;
}

// Float32Array を base64 にする（Swift には文字列で渡す）。
function base64(samples) {
  const view = new Uint8Array(samples.buffer, samples.byteOffset, samples.byteLength);
  let binary = "";
  for (let i = 0; i < view.length; i += 0x8000) {
    binary += String.fromCharCode.apply(null, view.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

window.chibi = {
  /** モデルを読み込み、サンプリング周波数を返す。 */
  async prepare() {
    return (await ready()).sampleRate;
  },

  /**
   * 文章を音にする。文ごとに合成してつなぎ、音量の山をそろえる。読めない文（日本語でない文や記号だけの文）は飛ばす。
   * 返すのは { audio: base64 の Float32（モノラル）, count: 音にした発話の数 }。
   */
  async synthesize(text, voice) {
    const chibi = await ready();
    const parts = [];
    for (const sentence of sentences(finished(text))) {
      for (const utterance of chibi.utterances(sentence)) parts.push(chibi.synthesize(utterance, { voice }));
    }
    const audio = new Float32Array(parts.reduce((sum, part) => sum + part.length, 0));
    let offset = 0;
    for (const part of parts) {
      audio.set(part, offset);
      offset += part.length;
    }
    limitPeak(audio);
    return { audio: base64(audio), count: parts.length };
  },
};
