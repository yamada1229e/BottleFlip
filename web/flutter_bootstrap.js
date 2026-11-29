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

let observedRegistration, inspectRegistration, failedCandidate;
let watchedWorker;

function observeRegistration(registration, candidate) {
  if (inspectRegistration) {
    observedRegistration.removeEventListener("updatefound", inspectRegistration);
    navigator.serviceWorker.removeEventListener("controllerchange", inspectRegistration);
  }
  observedRegistration = registration;
  const inspect = () => {
    const waiting = registration.waiting;
    window.bottleFlipUpdateReady?.(Boolean(waiting && navigator.serviceWorker.controller));
    const worker = registration.installing;
    if (!worker || worker === watchedWorker) return;
    watchedWorker = worker;
    const changed = () => {
      if (!["installed", "redundant", "activated"].includes(worker.state)) return;
      worker.removeEventListener("statechange", changed);
      if (inspectRegistration !== inspect) return;
      if (worker.state === "redundant" && worker.scriptURL === candidate.href &&
          (!observedRegistration.installing || observedRegistration.installing === worker) &&
          !observedRegistration.waiting) {
        failedCandidate = candidate.searchParams.get("version");
        window.bottleFlipOfflineIssue?.(true);
      } else if (worker.state !== "redundant" && worker.scriptURL === candidate.href) {
        failedCandidate = undefined;
        window.bottleFlipOfflineIssue?.(false);
      }
      if (inspectRegistration === inspect) inspect();
    };
    worker.addEventListener("statechange", changed);
    changed();
  };
  inspectRegistration = inspect;
  watchedWorker = undefined;
  registration.addEventListener("updatefound", inspect);
  navigator.serviceWorker.addEventListener("controllerchange", inspect);
  inspect();
}

async function installOfflineCache(force) {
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
    if (response.headers.get("X-BottleFlip-Cached") === "1") {
      return navigator.serviceWorker.getRegistration(document.baseURI);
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
    const existing = await navigator.serviceWorker.getRegistration(document.baseURI);
    const sameCandidate = other => {
      if (!other) return false;
      const url = new URL(other.scriptURL);
      return url.searchParams.get("version") === version &&
        url.searchParams.get("renderer") === worker.searchParams.get("renderer");
    };
    if (existing && [existing.waiting, existing.installing, existing.active].some(sameCandidate)) {
      const known = [existing.waiting, existing.installing, existing.active].find(sameCandidate);
      observeRegistration(existing, new URL(known.scriptURL));
      return existing;
    }
    // Distinguish an explicit retry of a failed installation from the
    // browser's previous registration job for that same script URL.
    if (force && failedCandidate === version) worker.searchParams.set("retry", crypto.randomUUID());
    const registration = await withDeadline(navigator.serviceWorker.register(worker, {updateViaCache: "none"}), 20000);
    window.bottleFlipOfflineIssue?.(false);
    observeRegistration(registration, worker);
    return registration;
  } catch {
    window.bottleFlipOfflineIssue?.(true);
  } finally {
    clearTimeout(timer);
  }
}

let lastCheck = 0, checking, queuedCheck, visibleApp = false;
function checkUpdate(force) {
  lastCheck = Date.now();
  checking = installOfflineCache(force).finally(() => { checking = undefined; });
  return checking;
}

window.bottleFlipCheckUpdate = function(force = false) {
  if (checking) {
    if (!force) return checking;
    return queuedCheck ??= checking.then(() => {
      queuedCheck = undefined;
      return checkUpdate(true);
    });
  }
  if (!force && Date.now() - lastCheck < 120000) return Promise.resolve();
  return checkUpdate(force);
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
