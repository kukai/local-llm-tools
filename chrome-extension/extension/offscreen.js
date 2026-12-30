// chibi で読み上げる offscreen document。background.js が作り、使われない時間が続くと閉じる。
// 音にするのは chibi-worker.js（Worker）で、ここは届いた音を順に鳴らすだけにする。
// サービスワーカーは音を鳴らせないので、この画面を使う。
const IDLE_MS = 5 * 60 * 1000; // 読み上げが終わってからこの時間使われなければ、閉じてもらう（モデルのメモリを返す）
const GAP = 0.05; // 最初の音を鳴らすまでの余裕（秒）

let worker = null;
let context = null;
let playing = new Set(); // 鳴らしている、または鳴らす予定の音
let playAt = 0; // 次の音を鳴らし始める時刻（AudioContext の時計）
let current = 0; // いま読み上げている番号
let pending = null; // { id, reply }。最初の音が届いたら（失敗したら）background に返事をする
let finished = false; // Worker が最後の文まで音にしたか
let idleTimer = null;

function startWorker() {
  worker = new Worker("chibi-worker.js", { type: "module" });
  worker.onmessage = ({ data }) => onWorker(data);
  // モジュールの読み込みに失敗したとき（CSP などで WebAssembly を動かせないときも含む）
  worker.onerror = (event) => {
    event.preventDefault();
    fail(current, event.message || "chibi の Worker を起動できません（リポジトリから読み込んだときは、先に scripts/fetch-chibi-runtime.sh を実行してください）");
    worker.terminate();
    worker = null;
  };
}

function answer(id, result) {
  if (pending && pending.id === id) {
    pending.reply(result);
    pending = null;
  }
}

function fail(id, error) {
  if (pending && pending.id === id) {
    answer(id, { ok: false, error });
  } else if (id && id === current) {
    chrome.runtime.sendMessage({ type: "chibi-error", error });
  }
  stop();
}

function idleLater() {
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => chrome.runtime.sendMessage({ type: "chibi-idle" }), IDLE_MS);
}

function onWorker(data) {
  if (data.id !== current) return; // 止めた読み上げの残り
  if (data.type === "ready") {
    console.log(`chibi: モデルの準備に ${data.ms} ms（声: ${data.voices.join(", ")}）`);
  } else if (data.type === "audio") {
    play(data.audio, data.sampleRate);
    answer(data.id, { ok: true, type: "speaking", engine: "chibi" });
  } else if (data.type === "done") {
    finished = true;
    if (data.count === 0) fail(data.id, "chibi は日本語の文しか読めません");
    else if (playing.size === 0) idleLater();
  } else if (data.type === "error") {
    fail(data.id, data.error);
  }
}

function play(samples, sampleRate) {
  context ??= new AudioContext();
  if (context.state === "suspended") context.resume();
  const buffer = context.createBuffer(1, samples.length, sampleRate);
  buffer.copyToChannel(samples, 0);
  const source = context.createBufferSource();
  source.buffer = buffer;
  source.connect(context.destination);
  const at = Math.max(context.currentTime + GAP, playAt);
  source.start(at);
  playAt = at + buffer.duration;
  playing.add(source);
  source.onended = () => {
    playing.delete(source);
    if (finished && playing.size === 0) idleLater();
  };
}

function stop() {
  const stopped = playing.size > 0 || current !== 0;
  current = 0;
  worker?.postMessage({ type: "stop" });
  for (const source of playing) {
    source.onended = null;
    source.stop();
  }
  playing.clear();
  playAt = 0;
  idleLater();
  return stopped;
}

let nextId = 1;

chrome.runtime.onMessage.addListener((message, _sender, reply) => {
  if (message.target !== "offscreen") return false;
  if (message.type === "speak") {
    stop();
    answer(pending?.id, { ok: false, error: "次の読み上げで止めました" });
    clearTimeout(idleTimer);
    if (!worker) startWorker();
    current = nextId++;
    finished = false;
    pending = { id: current, reply };
    worker.postMessage({ type: "speak", id: current, text: message.text, voice: message.voice, speed: message.speed });
    return true; // 最初の音が届くか失敗するまで返事を待たせる
  }
  if (message.type === "stop") {
    answer(pending?.id, { ok: false, error: "止めました" });
    reply({ ok: true, type: "stopped", stopped: stop() });
  }
  return false;
});
