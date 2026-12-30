// chibi-tts（chibi-runtime の WebAssembly）で文を音にする Worker。offscreen.js が作る。
// 文ごとに音にして送るので、長い文章でも最初の文から鳴らせる。文と文の間でメッセージを受け取り、
// 止められたら（current が変わったら）残りの文は音にしない。
import { limitPeak, load } from "./vendor/chibi-runtime/js/tts.mjs";
import { finished, sentences } from "./vendor/chibi-runtime/js/frontend.js";

let speaker = null; // 読み込み中か読み込んだ Speaker の Promise。失敗したら次の読み上げで読み込み直す
let current = 0; // いま読み上げている番号。止めたら 0

// 初回はモデル（chibi-tts と chibi-yomi で約 10 MB）を Hugging Face から取り、Cache Storage に置く。
// 2 回目からはそこから読む。どちらでも大きさと SHA-256 を確かめる（chibi-runtime の load がする）。
function ready() {
  speaker ??= load("chibi-tts").catch((error) => {
    speaker = null;
    // fetch がつながらないと TypeError になる
    const hint = error instanceof TypeError ? "（初めてはネットにつながっている必要があります）" : "";
    throw new Error(`chibi のモデルを用意できません${hint}: ${error?.message ?? error}`);
  });
  return speaker;
}

// 文と文の間で、止めるメッセージを受け取れるようにする。
const breathe = () => new Promise((resolve) => setTimeout(resolve, 0));

async function speak({ id, text, voice, speed }) {
  current = id;
  const started = performance.now();
  const chibi = await ready();
  postMessage({ type: "ready", id, ms: Math.round(performance.now() - started), voices: chibi.voices });
  let count = 0;
  for (const sentence of sentences(finished(text))) {
    if (current !== id) return;
    for (const utterance of chibi.utterances(sentence)) {
      const audio = chibi.synthesize(utterance, { voice, speed });
      limitPeak(audio);
      postMessage({ type: "audio", id, audio, sampleRate: chibi.sampleRate }, [audio.buffer]);
      count += 1;
    }
    await breathe();
  }
  postMessage({ type: "done", id, count });
}

onmessage = ({ data }) => {
  if (data.type === "stop") {
    current = 0;
  } else if (data.type === "speak") {
    speak(data).catch((error) => postMessage({ type: "error", id: data.id, error: String(error?.message ?? error) }));
  }
};
