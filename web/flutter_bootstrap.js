{{flutter_js}}
{{flutter_build_config}}

// Flutter starts independently of offline installation and AI downloads.
Promise.resolve(_flutter.loader.load({
  config: {
    canvasKitBaseUrl: new URL("canvaskit/", document.baseURI).href,
    fontFallbackBaseUrl: new URL("fonts-offline/", document.baseURI).href,
  },
})).catch(() => window.bottleFlipStartupProblem?.());

function withDeadline(promise, milliseconds) {
  let timer;
  return Promise.race([
    promise, new Promise((_, reject) => { timer = setTimeout(() => reject(Error("timeout")), milliseconds); }),
  ]).finally(() => clearTimeout(timer));
}

function usedRenderer() {
  const base = new URL("canvaskit/", document.baseURI).href;
  const urls = performance.getEntriesByType("resource").map(item => item.name.split("?")[0]);
  for (const variant of ["chromium", "webparagraph"]) {
    if (urls.includes(base + variant + "/canvaskit.wasm") || urls.includes(base + variant + "/canvaskit.js")) return variant;
  }
  return "full";
}

async function installOfflineCache() {
  if (!navigator.serviceWorker || !globalThis.crypto?.subtle) return;
  const aborter = new AbortController();
  const timer = setTimeout(() => aborter.abort(), 15000);
  try {
    const response = await fetch(new URL("precache_manifest.json", document.baseURI), {
      cache: "no-cache", redirect: "error", signal: aborter.signal,
    });
    if (!response.ok || !response.body || !response.headers.get("content-type")?.includes("json")) {
      throw Error("Release manifest unavailable");
    }
    const reader = response.body.getReader();
    const buffer = new Uint8Array(256 * 1024);
    let size = 0;
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value.length > buffer.length - size) throw Error("Invalid manifest size");
        buffer.set(value, size);
        size += value.length;
      }
    } finally {
      await reader.cancel();
      reader.releaseLock();
    }
    const manifest = buffer.subarray(0, size);
    if (JSON.parse(new TextDecoder("utf-8", {fatal: true}).decode(manifest)).version !== 2) throw Error("Unprepared release");
    const digest = await crypto.subtle.digest("SHA-256", manifest);
    const version = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    const worker = new URL("bottleflip-worker.js", document.baseURI);
    worker.searchParams.set("version", version);
    worker.searchParams.set("renderer", usedRenderer());
    const registration = await withDeadline(navigator.serviceWorker.register(worker, {updateViaCache: "none"}), 20000);
    window.bottleFlipOfflineIssue?.(false);
    const check = () => {
      if (registration.waiting && navigator.serviceWorker.controller) window.bottleFlipUpdateReady?.();
      const installing = registration.installing;
      if (!installing) return;
      const changed = () => {
        if (installing.state === "installed" && navigator.serviceWorker.controller) window.bottleFlipUpdateReady?.();
        if (installing.state === "redundant") window.bottleFlipOfflineIssue?.(true);
        if (["installed", "redundant", "activated"].includes(installing.state)) {
          installing.removeEventListener("statechange", changed);
        }
      };
      installing.addEventListener("statechange", changed);
      changed();
    };
    check();
    return registration;
  } catch {
    window.bottleFlipOfflineIssue?.(true);
  } finally {
    clearTimeout(timer);
  }
}

let lastCheck = 0, checking, visibleApp = false;
window.bottleFlipCheckUpdate = function(force = false) {
  if (checking) return checking;
  if (!force && Date.now() - lastCheck < 120000) return Promise.resolve();
  lastCheck = Date.now();
  checking = installOfflineCache().finally(() => { checking = undefined; });
  return checking;
};
window.addEventListener("flutter-first-frame", () => {
  visibleApp = true;
  window.bottleFlipCheckUpdate();
}, {once: true});
window.addEventListener("online", () => { if (visibleApp) window.bottleFlipCheckUpdate(); });
document.addEventListener("visibilitychange", () => {
  if (visibleApp && document.visibilityState === "visible") window.bottleFlipCheckUpdate();
});
setInterval(() => {
  if (visibleApp && document.visibilityState === "visible") window.bottleFlipCheckUpdate();
}, 300000);

// A new installation may not yet control the page when the user first opens
// the camera. Use the active worker for prefetch, without waiting on updates.
window.bottleFlipCacheVision = async function() {
  if (!navigator.serviceWorker || !globalThis.crypto?.subtle) return;
  let active = navigator.serviceWorker.controller;
  if (!active) {
    const registration = await (checking ?? window.bottleFlipCheckUpdate(true));
    if (!registration) return; // Local development has no signed release manifest.
    active = (await withDeadline(navigator.serviceWorker.ready, 120000)).active;
  }
  // A tab finishing its first upgrade can still have a PIECE 2 controller,
  // which already includes all AI assets. It has no message protocol.
  if (!new URL(active.scriptURL).searchParams.has("renderer")) return;
  await window.bottleFlipOfflineCommand(active, "prepare-vision");
};
