// JavaScriptCore の JSContext で chibi-runtime を動かすための JavaScript。
//
// JSContext には、ブラウザーにある TextDecoder / TextEncoder / fetch / crypto / ES モジュールがない。
// - TextDecoder / TextEncoder（UTF-8 だけ）は、ここで足す
// - fetch と crypto（モデルの取得と SHA-256 の確認）は使わない。Swift が取って確かめ、ファイルから読む
// - ES モジュールは、chibi-runtime が使う import / export の書き方だけを関数に書き換えて読む。
//   書き換えられない import / export が残ったら、読み込みを止めてエラーにする（版を上げたときに気づけるように）
//
// Swift から渡すもの: __readText(path)、__readBytes(path)（Uint8Array）、__log(text)
let prelude = #"""
"use strict";

globalThis.console = {
  log: (...a) => __log(a.join(" ")),
  warn: (...a) => __log(a.join(" ")),
  error: (...a) => __log(a.join(" ")),
};

globalThis.TextDecoder = class {
  decode(bytes) {
    if (!bytes) return "";
    let out = "";
    for (let i = 0; i < bytes.length;) {
      let c = bytes[i++];
      if (c >= 0xf0) c = ((c & 7) << 18) | ((bytes[i++] & 63) << 12) | ((bytes[i++] & 63) << 6) | (bytes[i++] & 63);
      else if (c >= 0xe0) c = ((c & 15) << 12) | ((bytes[i++] & 63) << 6) | (bytes[i++] & 63);
      else if (c >= 0xc0) c = ((c & 31) << 6) | (bytes[i++] & 63);
      out += String.fromCodePoint(c);
    }
    return out;
  }
};

globalThis.TextEncoder = class {
  encode(text) {
    const binary = unescape(encodeURIComponent(text));
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }
};

const modules = new Map();

function resolvePath(from, spec) {
  const parts = from.split("/").slice(0, -1);
  for (const part of spec.split("/")) {
    if (part === "..") parts.pop();
    else if (part !== ".") parts.push(part);
  }
  return parts.join("/");
}

const define = (exports, name, get) => Object.defineProperty(exports, name, { get, enumerable: true });

// "a, b as c" -> [["a", "a"], ["b", "c"]]
const names = (list) => list.split(",").map((s) => s.trim()).filter(Boolean)
  .map((s) => { const [local, exported] = s.split(/\s+as\s+/); return [local, exported ?? local]; });

function transform(source, path) {
  const out = source
    .replace(/^import\s+(\w+)\s+from\s+("[^"]+");?$/gm, "const $1 = __require($2).default;")
    .replace(/^import\s*\{([^}]*)\}\s*from\s*("[^"]+");?$/gm,
             (_, list, from) => `const { ${names(list).map(([a, b]) => `${a}: ${b}`).join(", ")} } = __require(${from});`)
    .replace(/^export\s*\{([^}]*)\}\s*from\s*("[^"]+");?$/gm,
             (_, list, from) => names(list).map(([a, b]) => `__define(exports, "${b}", () => __require(${from}).${a});`).join(" "))
    .replace(/^export\s*\{([^}]*)\};?$/gm,
             (_, list) => names(list).map(([a, b]) => `__define(exports, "${b}", () => ${a});`).join(" "))
    .replace(/^export\s+default\s+/m, "exports.default = ")
    .replace(/^export\s+((?:async\s+)?function\*?|class|const|let|var)\s+(\w+)/gm, `__define(exports, "$2", () => $2); $1 $2`)
    .replace(/import\.meta\.url/g, "__meta.url")
    .replace(/\bimport\(/g, "__import(");
  const left = out.match(/^\s*(import|export)\b.*$/m);
  if (left) throw new Error(`${path} の「${left[0].trim()}」を読み込めません`);
  return out;
}

function require(path) {
  if (modules.has(path)) return modules.get(path);
  const source = __readText(path);
  if (source == null) throw new Error(`${path} がありません`);
  const exports = {};
  modules.set(path, exports);
  const local = (spec) => require(resolvePath(path, spec));
  new Function("exports", "__require", "__import", "__meta", "__define", '"use strict";\n' + transform(source, path))(
    exports, local, async (spec) => local(spec), { url: "file://" + path }, define);
  return exports;
}

// Swift から呼ぶもの
globalThis.chibi = {
  // 取るファイル: chibi-tts と chibi-yomi のモデル（chibi-runtime の既定の int4）と、chibi-yomi の英単語の辞書
  files(root) {
    const { resolve, urlOf } = require(`${root}/js/fetch.mjs`);
    return ["chibi-tts", "chibi-yomi", "chibi-yomi:words"].map((name) => {
      const { file } = resolve(name);
      return { name, file: file.file.split("/").pop(), url: urlOf(name), size: file.size, sha256: file.sha256 };
    });
  },

  // tts.mjs の load() と同じことを、fetch を使わずにする
  open(root, ttsModel, yomiModel, words) {
    const { relaxed, place } = require(`${root}/js/load.mjs`);
    const build = relaxed ? "relaxed" : "simd";
    const runtime = (crate) => {
      const module = require(`${root}/dist/${crate}/web/${build}/chibi_${crate}.js`);
      module.initSync({ module: __readBytes(`${root}/dist/${crate}/web/${build}/chibi_${crate}_bg.wasm`) });
      return module;
    };
    const yomi = runtime("yomi");
    place(yomi, __readBytes(yomiModel));
    const reader = yomi.Reader.from_reserved();
    reader.set_dictionary(__readText(words));
    const tts = runtime("tts");
    place(tts, __readBytes(ttsModel));
    const { Speaker, limitPeak } = require(`${root}/js/tts.mjs`);
    this.speaker = new Speaker(tts.Synthesizer.from_reserved(), reader);
    this.limitPeak = limitPeak;
    const { finished, sentences } = require(`${root}/js/frontend.js`);
    this.split = (text) => [...sentences(finished(text))];
    return { build, voices: this.speaker.voices, sampleRate: this.speaker.sampleRate };
  },

  sentences(text) {
    return this.split(text);
  },

  // 1 文の音（Float32Array）。読めない文（記号だけなど）は長さ 0
  synthesize(sentence, voice, speed) {
    const parts = this.speaker.utterances(sentence).map((utterance) => {
      const audio = this.speaker.synthesize(utterance, { voice, speed });
      this.limitPeak(audio);
      return audio;
    });
    const all = new Float32Array(parts.reduce((sum, p) => sum + p.length, 0));
    let at = 0;
    for (const p of parts) {
      all.set(p, at);
      at += p.length;
    }
    return all;
  },
};
"""#
