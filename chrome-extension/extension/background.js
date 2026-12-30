// 右クリックのメニューから、選んだ文を読み上げる。読み上げのエンジンは 2 つ:
//   irodori: Mac の speak（Irodori-TTS）。ネイティブホスト経由
//   chibi:   拡張に入れた chibi-tts（WebAssembly）。offscreen document で鳴らす。Mac 側がなくても動く
// 設定の engine は auto（既定）/ irodori / chibi。auto はホストがあれば irodori、なければ chibi。
// irodori を選んでいても、ネイティブホストが見つからなければ chibi で読み上げる（そのことをアイコンのタイトルに出す）。
// 読み上げ中に別の文を選ぶと、前の読み上げを止めてから読み上げる。
// 拡張のアイコンを右クリックすると「読み上げを止める」がある。
const HOST = "local_llm_tools";
const MENU_SPEAK = "speak-selection";
const MENU_STOP = "speak-stop";
const OFFSCREEN = "offscreen.html";
// 設定の既定値。voice は irodori の声（空なら設定ファイル）、chibiVoice は chibi の声。
// speed は両方で使う（null なら irodori は設定ファイル、chibi は 1.0 倍）
const DEFAULTS = { engine: "auto", speed: null, voice: "", chibiVoice: "mio" };
// ネイティブホストが登録されていない（またはこの拡張に許されていない）ときの Chrome のメッセージ
const HOST_MISSING = /native messaging host not found|access to the specified native messaging host is forbidden/i;

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({
    id: MENU_SPEAK,
    title: "選んだ文を読み上げる",
    contexts: ["selection"],
  });
  chrome.contextMenus.create({
    id: MENU_STOP,
    title: "読み上げを止める",
    contexts: ["action"],
  });
});

// うまくいかなかったときは、アイコンに印を付けて理由をタイトル（マウスを重ねると出る）に書く。
function showError(message) {
  chrome.action.setBadgeBackgroundColor({ color: "#b00020" });
  chrome.action.setBadgeText({ text: "!" });
  chrome.action.setTitle({ title: "local-llm-tools: " + message });
}

function clearError(note) {
  chrome.action.setBadgeText({ text: "" });
  chrome.action.setTitle({ title: "local-llm-tools" + (note ? ": " + note : "") });
}

const errorText = (error) => String((error && error.message) || error);

// ネイティブホストに送り、返事を返す。うまくいかなければ { ok: false, error }。
// ホストが見つからないときは missing: true を付ける。
function native(message) {
  return new Promise((resolve) => {
    chrome.runtime.sendNativeMessage(HOST, message, (reply) => {
      if (chrome.runtime.lastError) {
        const error = chrome.runtime.lastError.message;
        resolve({ ok: false, error, missing: HOST_MISSING.test(error) });
      } else if (!reply || !reply.ok) {
        resolve({ ok: false, error: (reply && reply.error) || "返事がありません" });
      } else {
        resolve(reply);
      }
    });
  });
}

// --- chibi（offscreen document） ---

let creating = null;

async function hasOffscreen() {
  const contexts = await chrome.runtime.getContexts({ contextTypes: ["OFFSCREEN_DOCUMENT"] });
  return contexts.length > 0;
}

async function ensureOffscreen() {
  if (await hasOffscreen()) return;
  creating ??= chrome.offscreen
    .createDocument({
      url: OFFSCREEN,
      // AUDIO_PLAYBACK だけだと、音が鳴らない時間が 30 秒続くと閉じられる。初回のモデル取得の間や、
      // 次の読み上げまでモデルを持っておくため WORKERS も付け、閉じるのは offscreen.js の合図（chibi-idle）でする
      reasons: ["AUDIO_PLAYBACK", "WORKERS"],
      justification: "chibi-tts（WebAssembly）を Worker で動かし、選んだ文を読み上げる",
    })
    .finally(() => {
      creating = null;
    });
  await creating;
}

async function chibi(message) {
  await ensureOffscreen();
  return chrome.runtime.sendMessage({ target: "offscreen", ...message });
}

async function stopChibi() {
  if (!(await hasOffscreen())) return { ok: true, type: "stopped", stopped: false };
  return chibi({ type: "stop" });
}

// --- 読み上げ ---

async function speak(text, settings) {
  const s = { ...DEFAULTS, ...settings };
  if (s.engine !== "chibi") {
    await stopChibi();
    // ホストは speak を走らせたらすぐ返事をする。読み上げが終わるのは待たない。
    // 速さと声はポップアップで選んだもの。選んでいなければ speak の設定ファイルに任せる。
    // ホストが見つからなければ chibi で読み上げる。
    const reply = await native({ type: "speak", text, speed: s.speed, voice: s.voice });
    if (!reply.missing) {
      if (reply.ok) await chrome.storage.session.set({ irodoriActive: true });
      return { ...reply, engine: "irodori" };
    }
  } else if ((await chrome.storage.session.get({ irodoriActive: false })).irodoriActive) {
    // 前の読み上げが irodori なら止めておく（ホストがなくなっていても気にしない）
    await native({ type: "stop" });
  }
  await chrome.storage.session.set({ irodoriActive: false });
  const reply = await chibi({ type: "speak", text, voice: s.chibiVoice, speed: s.speed ?? 1 });
  return { ...reply, engine: "chibi", fallback: s.engine === "irodori" };
}

// 両方のエンジンを止める。ホストが見つからないのはエラーにしない（chibi だけで使っているとき）。
async function stop() {
  const [irodori, chibiReply] = await Promise.all([
    native({ type: "stop" }),
    stopChibi().catch((error) => ({ ok: false, error: errorText(error) })),
  ]);
  if (!irodori.ok && !irodori.missing) return irodori;
  if (!chibiReply.ok) return chibiReply;
  await chrome.storage.session.set({ irodoriActive: false });
  return { ok: true, type: "stopped", stopped: Boolean(irodori.stopped || chibiReply.stopped) };
}

function report(reply) {
  if (!reply.ok) showError(reply.error);
  else if (reply.fallback) clearError("Mac の受け口が見つからないので chibi で読み上げています");
  else clearError();
}

// 選んだ文を、改行を残して返す。info.selectionText は改行が空白に変わっていて、見出しや箇条書きが
// 1 文につながってしまうので、ページから読み直す（メニューを押したタブだけ、activeTab で許される）。
// 読めないとき（PDF、別のサイトの iframe、chrome:// のページなど）や、同じ文でないときは info.selectionText を使う。
async function selectedText(info, tab) {
  const squeeze = (text) => text.replace(/\s+/g, "");
  try {
    const read = chrome.scripting.executeScript({
      target: { tabId: tab.id, frameIds: [info.frameId ?? 0] },
      func: () => getSelection().toString(),
    });
    // ページが固まっていると返ってこないので、待つのは 1 秒まで
    const timeout = new Promise((resolve) => setTimeout(resolve, 1000, []));
    const [frame] = await Promise.race([read, timeout]);
    if (frame?.result && squeeze(frame.result) === squeeze(info.selectionText)) return frame.result;
  } catch {
    // 読めないページ
  }
  return info.selectionText;
}

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId === MENU_SPEAK && info.selectionText) {
    const text = await selectedText(info, tab);
    const settings = await chrome.storage.local.get(DEFAULTS);
    report(await speak(text, settings).catch((error) => ({ ok: false, error: errorText(error) })));
  } else if (info.menuItemId === MENU_STOP) {
    report(await stop());
  }
});

// ポップアップ（settings.js）と offscreen.js からのメッセージ。offscreen 宛て（target あり）は受け取らない。
chrome.runtime.onMessage.addListener((message, _sender, reply) => {
  if (message.target) return false;
  if (message.type === "speak") {
    speak(message.text, message.settings)
      .catch((error) => ({ ok: false, error: errorText(error) }))
      .then((result) => {
        report(result);
        reply(result);
      });
    return true;
  }
  if (message.type === "chibi-error") {
    showError(message.error);
  } else if (message.type === "chibi-idle") {
    hasOffscreen().then((has) => has && chrome.offscreen.closeDocument());
  }
  return false;
});
