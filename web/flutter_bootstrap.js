{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    canvasKitBaseUrl: new URL("canvaskit/", document.baseURI).href,
    fontFallbackBaseUrl: new URL("fonts-offline/", document.baseURI).href,
  },
});

// The release build publishes a manifest with the content hashes used for
// the offline cache. Development builds do not install a service worker.
async function installOfflineCache() {
  if (!("serviceWorker" in navigator) || !globalThis.crypto?.subtle) return;
  try {
    const response = await fetch(new URL("precache_manifest.json", document.baseURI), {
      cache: "no-cache",
      redirect: "error",
    });
    if (!response.ok || !response.body || !response.headers.get("content-type")?.includes("json")) return;
    const reader = response.body.getReader();
    const buffer = new Uint8Array(256 * 1024);
    let size = 0;
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value.length > buffer.length - size) return;
        buffer.set(value, size);
        size += value.length;
      }
    } finally {
      await reader.cancel();
      reader.releaseLock();
    }
    const manifest = buffer.subarray(0, size);
    if (JSON.parse(new TextDecoder().decode(manifest)).version !== 2) return;
    const digest = await crypto.subtle.digest("SHA-256", manifest);
    const version = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    const worker = new URL("bottleflip-worker.js", document.baseURI);
    worker.searchParams.set("version", version);
    const registration = await navigator.serviceWorker.register(worker, { updateViaCache: "none" });
    if (registration.waiting && navigator.serviceWorker.controller) {
      window.bottleFlipUpdateReady?.();
    }
    const installing = registration.installing;
    if (installing && navigator.serviceWorker.controller) {
      const ready = () => {
        if (installing.state === 'installed') window.bottleFlipUpdateReady?.();
      };
      installing.addEventListener('statechange', ready);
      ready();
    }
  } catch (error) {
    console.warn("BottleFlip offline cache could not be installed.", error);
  }
}

let lastCheck = 0;
let checking;
window.bottleFlipCheckUpdate = function(force = false) {
  if (checking) return checking;
  if (!force && Date.now() - lastCheck < 120000) return Promise.resolve();
  lastCheck = Date.now();
  checking = installOfflineCache().finally(() => { checking = undefined; });
  return checking;
};
window.bottleFlipCheckUpdate();
window.addEventListener('online', () => window.bottleFlipCheckUpdate());
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') window.bottleFlipCheckUpdate();
});
setInterval(() => {
  if (document.visibilityState === 'visible') window.bottleFlipCheckUpdate();
}, 300000);
