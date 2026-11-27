const root = new URL(self.registration.scope);
const version = new URL(self.location.href).searchParams.get("version");
const prefix = "bottleflip:" + root.href + ":";
const cacheName = prefix + version;
const manifestUrl = new URL("precache_manifest.json", root).href;
const indexUrl = new URL("index.html", root).href;
const digestPattern = /^[a-f0-9]{64}$/;
const maxManifestBytes = 256 * 1024;
const maxAssetBytes = 32 * 1024 * 1024;
const maxCacheBytes = 128 * 1024 * 1024;

async function sha256(bytes) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}

async function readBounded(response, limit) {
  if (!response.ok || !response.body) throw new Error("Missing offline resource");
  const reader = response.body.getReader();
  const buffer = new Uint8Array(limit);
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return buffer.subarray(0, size);
      if (value.length > limit - size) throw new Error("Offline resource is too large");
      buffer.set(value, size);
      size += value.length;
    }
  } finally {
    await reader.cancel();
    reader.releaseLock();
  }
}

function verifiedEntries(manifest) {
  if (manifest.version !== 2 || !Array.isArray(manifest.entries) ||
      manifest.entries.length === 0 || manifest.entries.length > 512) {
    throw new Error("Unsupported offline manifest");
  }
  const entries = new Map();
  let total = 0;
  for (const { url, hash, size } of manifest.entries) {
    if (typeof url !== "string" || !/^[\w./-]+$/.test(url) ||
        url.split("/").some(part => part === "" || part === "." || part === "..") ||
        !digestPattern.test(hash) || typeof hash !== "string" ||
        !Number.isSafeInteger(size) || size < 0 || size > maxAssetBytes) {
      throw new Error("Invalid offline asset");
    }
    const href = new URL(url, root).href;
    if (!href.startsWith(root.href) || href === manifestUrl || entries.has(href)) {
      throw new Error("Unexpected offline asset URL");
    }
    entries.set(href, { hash, size });
    total += size;
    if (total > maxCacheBytes) throw new Error("Offline cache is too large");
  }
  if (!entries.has(indexUrl) || !entries.has(new URL("flutter_bootstrap.js", root).href)) {
    throw new Error("Incomplete offline manifest");
  }
  return entries;
}

async function fetchVerified(url, { hash, size }) {
  const response = await fetch(url, { cache: "no-store", redirect: "error" });
  const body = await readBounded(response, size);
  if (body.length !== size || await sha256(body) !== hash) {
    throw new Error("Offline asset integrity check failed");
  }
  const headers = new Headers(response.headers);
  headers.delete("content-encoding");
  headers.delete("content-length");
  return new Response(body, { headers });
}

self.addEventListener("install", event => event.waitUntil((async () => {
  if (typeof version !== "string" || !digestPattern.test(version)) throw new Error("Invalid offline version");
  const response = await fetch(manifestUrl, { cache: "no-store", redirect: "error" });
  const bytes = await readBounded(response, maxManifestBytes);
  if (await sha256(bytes) !== version) throw new Error("Offline manifest changed during installation");
  const manifest = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  const entries = verifiedEntries(manifest);
  const existed = await caches.has(cacheName);
  try {
    const cache = await caches.open(cacheName);
    for (const [url, metadata] of entries) {
      await cache.put(url, await fetchVerified(url, metadata));
    }
    await cache.put(manifestUrl, new Response(bytes, { headers: { "Content-Type": "application/json" } }));
  } catch (error) {
    if (!existed) await caches.delete(cacheName);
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
  if (request.method !== "GET" || !request.url.startsWith(root.href)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    // The bootstrap needs the latest manifest online to discover updates.
    if (request.url === manifestUrl) {
      try {
        const response = await fetch(request);
        if (response.ok) return response;
      } catch (_) {
        // Offline: the installed manifest still identifies the active build.
      }
      return (await cache.match(manifestUrl)) ?? Response.error();
    }
    const url = new URL(request.url);
    url.search = "";
    if (request.mode === "navigate" && url.href === root.href) url.href = indexUrl;
    return (await cache.match(url.href)) ?? fetch(request);
  })());
});
