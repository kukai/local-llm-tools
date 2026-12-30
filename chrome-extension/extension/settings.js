// 読み上げのエンジン、速さ、声を選ぶ欄。ポップアップとオプション画面の両方で、<div id="settings"> に作る。
// 選んだらすぐ chrome.storage.local に保存する。
// エンジンは 自動（既定）/ Irodori / chibi。自動はホストがあれば Irodori、なければ chibi。
// Irodori の声の一覧は、ホストが声のフォルダーの中の WAV を返したもの。chibi の声は拡張に入っている 2 つ。
// 試すときは background.js に頼む（右クリックの読み上げと同じく、ホストがなければ chibi で読み上げる）。
const SETTINGS_HOST = "local_llm_tools";
const SPEEDS = [["0.8", "0.8"], ["1", "1.0"], ["1.1", "1.1"], ["1.25", "1.25"], ["1.5", "1.5"], ["1.75", "1.75"], ["2", "2.0"]];
const CHIBI_VOICES = ["mio", "yamato"];
const SETTINGS_DEFAULTS = { engine: "auto", speed: null, voice: "", chibiVoice: "mio" };
const HOST_MISSING_RE = /native messaging host not found|access to the specified native messaging host is forbidden/i;

(() => {
  const root = document.getElementById("settings");

  function element(tag, props = {}, children = []) {
    const node = Object.assign(document.createElement(tag), props);
    node.append(...children);
    return node;
  }

  function option(value, label) {
    return element("option", { value, textContent: label });
  }

  const engineSelect = element("select", {}, [
    option("auto", "自動（Mac の speak があれば使う）"),
    option("irodori", "Irodori（Mac の speak）"),
    option("chibi", "chibi（拡張だけで動く）"),
  ]);
  const defaultSpeed = option("", "設定どおり（設定ファイル）");
  const speedSelect = element("select", {}, [
    defaultSpeed,
    ...SPEEDS.map(([value, label]) => option(value, `${label} 倍`)),
  ]);
  const voiceSelect = element("select", {}, [option("", "設定どおり（設定ファイル）")]);
  const chibiVoiceSelect = element("select", {}, CHIBI_VOICES.map((name) => option(name, name)));
  const voiceRow = element("label", {}, ["声（参照音声）", voiceSelect]);
  const chibiVoiceRow = element("label", {}, ["chibi の声", chibiVoiceSelect]);
  const voicesNote = element("p", { className: "note" });
  const engineNote = element("p", { className: "note" });
  const tryButton = element("button", { textContent: "この設定で試す" });
  const status = element("p", { className: "settings-status" });
  root.append(
    element("label", {}, ["読み上げのエンジン", engineSelect]),
    engineNote,
    element("label", {}, ["読み上げの速さ", speedSelect]),
    voiceRow,
    voicesNote,
    chibiVoiceRow,
    tryButton,
    status
  );

  let hostMissing = false; // ネイティブホストが見つからない（irodori を選んでいても chibi で読み上げる）

  function show(text, ng) {
    status.textContent = text;
    status.classList.toggle("ng", Boolean(ng));
  }

  function current() {
    return {
      engine: engineSelect.value,
      speed: speedSelect.value === "" ? null : Number(speedSelect.value),
      voice: voiceSelect.value,
      chibiVoice: chibiVoiceSelect.value,
    };
  }

  // 選んだエンジンと、ホストが見つかるかに合わせて、出す欄と説明を変える。
  // ホストが見つかるかは、声の一覧を頼んだ返事でわかる（わかるまでは見つかるものとして出す）。
  function layout() {
    const engine = engineSelect.value;
    const chibi = engine === "chibi" || hostMissing; // 実際に chibi で読み上げるか
    defaultSpeed.textContent = chibi ? "標準（1.0 倍）" : "設定どおり（設定ファイル）";
    voiceRow.hidden = chibi;
    voicesNote.hidden = chibi;
    chibiVoiceRow.hidden = !chibi;
    const notes = [];
    if (engine === "irodori" && hostMissing) notes.push("Mac 側の受け口が見つからないので、chibi で読み上げます。");
    if (engine === "auto" && hostMissing) notes.push("Mac の speak がないので、chibi で読み上げます。");
    if (chibi) notes.push("初めての読み上げで、モデル（約 10 MB）を Hugging Face から取ります。2 回目からは取りません。");
    engineNote.textContent = notes.join("");
    engineNote.hidden = notes.length === 0;
  }

  function save() {
    chrome.storage.local.set(current());
    layout();
    show("保存しました。次の読み上げから使います。");
  }

  chrome.storage.local.get(SETTINGS_DEFAULTS, ({ engine, speed, voice, chibiVoice }) => {
    engineSelect.value = engine;
    chibiVoiceSelect.value = chibiVoice;
    if (speed !== null) {
      if (![...speedSelect.options].some((o) => o.value === String(speed))) {
        speedSelect.append(option(String(speed), `${speed} 倍`));
      }
      speedSelect.value = String(speed);
    }
    layout();
    chrome.runtime.sendNativeMessage(SETTINGS_HOST, { type: "voices" }, (reply) => {
      if (chrome.runtime.lastError || !reply || !reply.ok) {
        const error = chrome.runtime.lastError ? chrome.runtime.lastError.message : reply && reply.error;
        if (HOST_MISSING_RE.test(error || "")) {
          hostMissing = true;
          layout();
        } else if (engineSelect.value !== "chibi") {
          show("Mac 側の受け口から声の一覧をもらえません: " + error, true);
        }
        return;
      }
      for (const name of reply.voices) {
        voiceSelect.append(option(name, name.replace(/\.wav$/i, "")));
      }
      voicesNote.textContent = `声は ${reply.dir} に WAV を置くと選べます（${reply.voices.length} 個）。`;
      if (voice && !reply.voices.includes(voice)) {
        show(`保存していた声「${voice}」が見つかりません。設定どおりの声になります。`, true);
      } else {
        voiceSelect.value = voice;
      }
    });
  });

  engineSelect.addEventListener("change", save);
  speedSelect.addEventListener("change", save);
  voiceSelect.addEventListener("change", save);
  chibiVoiceSelect.addEventListener("change", save);

  tryButton.addEventListener("click", () => {
    const settings = current();
    show(settings.engine === "chibi" || hostMissing ? "chibi を準備しています…" : "読み上げを頼んでいます…");
    const message = { type: "speak", text: "この速さと声で読み上げます。", settings };
    chrome.runtime.sendMessage(message, (reply) => {
      if (chrome.runtime.lastError) {
        show(chrome.runtime.lastError.message, true);
      } else if (!reply || !reply.ok) {
        show((reply && reply.error) || "返事がありません", true);
      } else if (reply.fallback) {
        show("Mac 側の受け口が見つからないので、chibi で読み上げています。");
      } else {
        show(reply.engine === "chibi" ? "chibi で読み上げています。" : "読み上げています。");
      }
    });
  });
})();
