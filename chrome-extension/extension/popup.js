// ネイティブホストに ping を送り、ask と speak が呼べる状態かを表示する。
// ホストは必須ではない。見つからなければ、読み上げは chibi（拡張だけで動く）で行うと出し、Mac なら登録の手順を添える
// （ホストは Mac 専用なので、ほかの OS では案内しない）。
// 読み上げのエンジン、速さ、声の欄は settings.js が作る。
const HOST = "local_llm_tools";
// ホストが登録されていない（またはこの拡張に許されていない）ときの Chrome のメッセージ
const POPUP_HOST_MISSING = /native messaging host not found|access to the specified native messaging host is forbidden/i;

const status = document.getElementById("status");
const hint = document.getElementById("hint");

function show(text, ng) {
  status.textContent = text;
  status.classList.toggle("ng", Boolean(ng));
}

chrome.runtime.sendNativeMessage(HOST, { type: "ping" }, async (reply) => {
  if (chrome.runtime.lastError) {
    const error = chrome.runtime.lastError.message;
    if (POPUP_HOST_MISSING.test(error)) {
      const { os } = await chrome.runtime.getPlatformInfo();
      if (os !== "mac") {
        show("読み上げは chibi（拡張だけで動く）で行います。");
        return;
      }
      show("Mac の speak / ask にはつながっていません。読み上げは chibi（拡張だけで動く）で行います。");
      hint.textContent =
        "Mac の speak / ask も使うときは、local-llm-tools のリポジトリの chrome-extension/ で次を実行して登録します。\n" +
        `./install-host.sh ${chrome.runtime.id}`;
      hint.hidden = false;
    } else {
      show("Mac 側の受け口につながりません。\n" + error, true);
    }
    return;
  }
  if (!reply || !reply.ok) {
    show("受け口がエラーを返しました: " + (reply && reply.error), true);
    return;
  }
  const lines = Object.entries(reply.tools).map(
    ([name, t]) => `${t.ok ? "✓" : "✗"} ${name}: ${t.path}`
  );
  const ng = Object.values(reply.tools).some((t) => !t.ok);
  show(`つながりました（protocol ${reply.protocol}）\n` + lines.join("\n"), ng);
});
