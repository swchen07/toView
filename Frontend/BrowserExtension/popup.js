const nativeAppIdentifier = "com.shawn.toview";
const extensionAPI = globalThis.browser ?? globalThis.chrome;
const usesPromiseAPI = typeof globalThis.browser !== "undefined";

const headline = document.querySelector("#headline");
const detail = document.querySelector("#detail");
const statusIcon = document.querySelector("#status-icon");

function showResult(kind, title, message) {
  headline.textContent = title;
  detail.textContent = message;
  statusIcon.classList.remove("success", "error");
  statusIcon.classList.add(kind);
  statusIcon.textContent = kind === "success" ? "✓" : "!";
}

function isSupportedURL(rawURL) {
  try {
    const url = new URL(rawURL);
    return (
      (url.protocol === "http:" || url.protocol === "https:") &&
      url.hostname.length > 0
    );
  } catch {
    return false;
  }
}

function sourceBrowser() {
  try {
    const extensionURL = extensionAPI.runtime.getURL("");
    if (extensionURL.startsWith("chrome-extension://")) {
      return "chrome";
    }
    if (extensionURL.startsWith("safari-web-extension://")) {
      return "safari";
    }
  } catch {
    // Fall back to the user agent when a browser omits runtime.getURL.
  }

  return /(?:Chrome|Chromium|CriOS|Edg)\//.test(navigator.userAgent)
    ? "chrome"
    : "safari";
}

function faviconURL(rawURL) {
  if (typeof rawURL !== "string") {
    return null;
  }

  const value = rawURL.trim();
  if (!value || value.length > 8192) {
    return null;
  }

  try {
    const url = new URL(value);
    return ["http:", "https:", "data:"].includes(url.protocol) ? value : null;
  } catch {
    return null;
  }
}

function queryActiveTab() {
  const query = { active: true, currentWindow: true };

  if (usesPromiseAPI) {
    return extensionAPI.tabs.query(query);
  }

  return new Promise((resolve, reject) => {
    extensionAPI.tabs.query(query, (tabs) => {
      const error = globalThis.chrome?.runtime?.lastError;
      if (error) {
        reject(new Error(error.message));
      } else {
        resolve(tabs);
      }
    });
  });
}

function sendNativeMessage(message) {
  if (usesPromiseAPI) {
    return extensionAPI.runtime.sendNativeMessage(nativeAppIdentifier, message);
  }

  return new Promise((resolve, reject) => {
    extensionAPI.runtime.sendNativeMessage(
      nativeAppIdentifier,
      message,
      (response) => {
        const error = globalThis.chrome?.runtime?.lastError;
        if (error) {
          reject(new Error(error.message));
        } else {
          resolve(response);
        }
      }
    );
  });
}

function friendlyError(error) {
  const message = error instanceof Error ? error.message : String(error ?? "");

  if (/native messaging host.*not found|specified native messaging host not found/i.test(message)) {
    return "未找到 toView 本机通信组件，请先安装并启动 toView App";
  }

  if (/access to the specified native messaging host is forbidden/i.test(message)) {
    return "Chrome 扩展尚未获准连接 toView，请重新安装本机通信组件";
  }

  if (
    /could not establish connection|message port closed|disconnected|native host has exited/i.test(
      message
    )
  ) {
    return "无法连接到 toView，请确认菜单栏 App 正在运行";
  }

  return message || "无法连接到 toView，请确认菜单栏 App 正在运行";
}

async function saveCurrentPage() {
  if (!extensionAPI?.tabs?.query || !extensionAPI?.runtime?.sendNativeMessage) {
    showResult("error", "扩展不可用", "当前浏览器不支持所需的 WebExtension API");
    return;
  }

  try {
    const [tab] = await queryActiveTab();

    if (!tab) {
      showResult("error", "无法保存", "没有找到当前标签页");
      return;
    }

    if (!isSupportedURL(tab.url)) {
      showResult(
        "error",
        "不支持此页面",
        "浏览器内部页、本地文件及其他非 HTTP(S) 地址无法保存"
      );
      return;
    }

    const title =
      typeof tab.title === "string" && tab.title.trim()
        ? tab.title.trim()
        : tab.url;

    const response = await sendNativeMessage({
      command: "savePage",
      page: {
        url: tab.url,
        title,
        faviconURL: faviconURL(tab.favIconUrl),
        sourceBrowser: sourceBrowser()
      }
    });

    if (!response || response.success !== true) {
      showResult(
        "error",
        "保存失败",
        response?.message || "toView 菜单栏 App 未响应"
      );
      return;
    }

    if (response.wasExisting) {
      showResult("success", "已更新", "网页已存在，已移到待看列表顶部");
    } else {
      showResult("success", "已保存", title);
    }
  } catch (error) {
    showResult("error", "保存失败", friendlyError(error));
  }
}

saveCurrentPage();
