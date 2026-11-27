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
    const response = await fetch(new URL("precache_manifest.json", document.baseURI), { cache: "no-cache" });
    if (!response.ok || !response.headers.get("content-type")?.includes("json")) return;
    const manifest = await response.arrayBuffer();
    const digest = await crypto.subtle.digest("SHA-256", manifest);
    const version = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    const worker = new URL("bottleflip-worker.js", document.baseURI);
    worker.searchParams.set("version", version);
    await navigator.serviceWorker.register(worker);
  } catch (error) {
    console.warn("BottleFlip offline cache could not be installed.", error);
  }
}

installOfflineCache();
