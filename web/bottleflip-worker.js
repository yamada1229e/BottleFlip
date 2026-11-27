const version = new URL(self.location.href).searchParams.get("version");
const prefix = "bottleflip:" + self.registration.scope + ":";
const cacheName = prefix + version;
const root = self.registration.scope;
const manifestUrl = new URL("precache_manifest.json", root).href;
const indexUrl = new URL("index.html", root).href;

async function cacheAsset(cache, url) {
  let failure;
  for (const delay of [0, 250, 800]) {
    if (delay) await new Promise(resolve => setTimeout(resolve, delay));
    try {
      const response = await fetch(url, { cache: "no-cache" });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      // Materialize the body before writing so the browser can release the
      // network stream before committing larger offline assets.
      const body = await response.arrayBuffer();
      const headers = new Headers(response.headers);
      headers.delete("content-encoding");
      headers.delete("content-length");
      await cache.put(url, new Response(body, { headers }));
      return;
    } catch (error) {
      failure = error;
    }
  }
  throw new Error(`Could not cache ${url}`, { cause: failure });
}

self.addEventListener("install", event => event.waitUntil((async () => {
  const response = await fetch(manifestUrl, { cache: "no-store" });
  if (!response.ok) throw new Error("Missing offline asset manifest");
  const manifest = await response.clone().json();
  const cache = await caches.open(cacheName);
  const assets = new Set(manifest.entries.map(({ url }) => new URL(url, root).href));
  assets.add(indexUrl);
  assets.delete(manifestUrl);
  try {
    for (const url of assets) await cacheAsset(cache, url);
    await cache.put(manifestUrl, response);
  } catch (error) {
    await caches.delete(cacheName);
    console.error("BottleFlip offline assets could not be saved.", error, error.cause?.name, error.cause?.message);
    throw error;
  }
})()));

self.addEventListener("activate", event => event.waitUntil((async () => {
  for (const name of await caches.keys()) {
    if (name.startsWith(prefix) && name !== cacheName) await caches.delete(name);
  }
  await self.clients.claim();
})()));

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET" || !request.url.startsWith(root)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    // Check for a new manifest while online and retain the active one offline.
    if (request.url === manifestUrl) {
      try {
        const response = await fetch(request);
        if (response.ok) return response;
      } catch (_) {
        // Offline: use the active build manifest.
      }
      return (await cache.match(request)) ?? Response.error();
    }
    if (request.mode === "navigate") return (await cache.match(indexUrl)) ?? fetch(request);
    return (await cache.match(request, { ignoreSearch: true })) ?? fetch(request);
  })());
});
