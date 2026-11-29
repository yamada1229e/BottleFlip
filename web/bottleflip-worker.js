const locationUrl = new URL(self.location.href);
const root = new URL(self.registration.scope);
const version = locationUrl.searchParams.get("version");
const variants = { full: "", chromium: "chromium/", webparagraph: "webparagraph/" };
const legacyRegistration = !locationUrl.searchParams.has("renderer");
const variant = locationUrl.searchParams.get("renderer") || "full";
const prefix = "bottleflip:" + root.href + ":";
const cacheName = prefix + version + ":" + variant;
const optionalCache = "bottleflip-optional:" + root.href;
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
  if (!response?.ok || !response.body) throw Error("Missing offline resource");
  const reader = response.body.getReader();
  const buffer = new Uint8Array(limit);
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return buffer.subarray(0, size);
      if (value.length > limit - size) throw Error("Offline resource is too large");
      buffer.set(value, size);
      size += value.length;
    }
  } finally {
    await reader.cancel();
    reader.releaseLock();
  }
}

function group(path) {
  if (path.startsWith("vision/")) return "vision";
  if (path.startsWith("bottle-inference-")) return legacyRegistration ? "core" : "vision";
  if (path.startsWith("canvaskit/")) {
    // A PIECE 2 bootstrap did not send the renderer during upgrade.
    // Its replacement must start offline on both Chromium and Safari.
    if (legacyRegistration && /^canvaskit\/(chromium\/)?canvaskit\.(js|wasm)$/.test(path)) return "core";
    const base = "canvaskit/" + variants[variant] + "canvaskit.";
    return path === base + "js" || path === base + "wasm" ? "core" : "other";
  }
  if (path.startsWith("assets/assets/fonts/NotoSansCJKjp-Regular.")) return "font";
  if (/^assets\/NOTICES[.]/.test(path) || path.endsWith(".txt")) return "notices";
  return "core";
}

function verifiedEntries(manifest) {
  if (manifest.version !== 2 || !Array.isArray(manifest.entries) ||
      manifest.entries.length === 0 || manifest.entries.length > 512) {
    throw Error("Unsupported offline manifest");
  }
  if (manifest.policy !== undefined &&
      (typeof manifest.policy !== "string" || !digestPattern.test(manifest.policy))) {
    throw Error("Invalid offline policy");
  }
  const entries = new Map();
  let total = 0;
  for (const { url, hash, size } of manifest.entries) {
    if (typeof url !== "string" || !/^[\w./-]+$/.test(url) ||
        url.split("/").some(part => part === "" || part === "." || part === "..") ||
        typeof hash !== "string" || !digestPattern.test(hash) ||
        !Number.isSafeInteger(size) || size < 0 || size > maxAssetBytes) {
      throw Error("Invalid offline asset");
    }
    const href = new URL(url, root).href;
    if (!href.startsWith(root.href) || href === manifestUrl || entries.has(href)) {
      throw Error("Unexpected offline asset URL");
    }
    const key = new URL(href);
    key.searchParams.set("bottleflip-sha256", hash);
    // Executable responses can have a new security policy with the same body.
    if (/\.(?:html|m?js)$/.test(url)) key.searchParams.set("policy-version", manifest.policy ?? version);
    entries.set(href, { hash, size, group: group(url), key: key.href });
    total += size;
    if (total > maxCacheBytes) throw Error("Offline cache is too large");
  }
  if (!entries.has(indexUrl) || !entries.has(new URL("flutter_bootstrap.js", root).href)) {
    throw Error("Incomplete offline manifest");
  }
  return entries;
}

// The deadline covers receipt of the body, including a stalled stream.
async function download(url, limit, timeout = 45000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeout);
  try {
    const response = await fetch(url, { cache: "no-store", redirect: "error", signal: controller.signal });
    const body = await readBounded(response, limit);
    const headers = new Headers(response.headers);
    // The verified body has been decoded. Keep CSP, isolation, permissions and
    // MIME headers from the publisher when delivering it from Cache Storage.
    headers.delete("content-encoding");
    headers.delete("content-length");
    headers.delete("transfer-encoding");
    return { body, headers };
  } finally {
    clearTimeout(timer);
  }
}

async function fetchVerified(url, { hash, size }, timeout) {
  const { body, headers } = await download(url, size, timeout);
  if (body.length !== size || await sha256(body) !== hash) throw Error("Offline asset integrity check failed");
  return { body, headers };
}

function assetResponse({body, headers}) {
  return new Response(body, {headers});
}

let catalog;
async function activeEntries(cache) {
  if (!catalog) {
    catalog = (async () => {
      const response = await cache.match(manifestUrl);
      const bytes = await readBounded(response, maxManifestBytes);
      if (await sha256(bytes) !== version) throw Error("Invalid installed manifest");
      return verifiedEntries(JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)));
    })().catch(error => { catalog = undefined; throw error; });
  }
  return catalog;
}

self.addEventListener("install", event => event.waitUntil((async () => {
  if (typeof version !== "string" || !digestPattern.test(version) ||
      !Object.hasOwn(variants, variant)) throw Error("Invalid offline version");
  const deadline = Date.now() + 120000;
  const { body } = await download(manifestUrl, maxManifestBytes, 12000);
  if (await sha256(body) !== version) throw Error("Offline manifest changed during installation");
  const entries = verifiedEntries(JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body)));
  const existed = await caches.has(cacheName);
  try {
    const cache = await caches.open(cacheName);
    for (const [url, metadata] of entries) {
      if (metadata.group !== "core") continue;
      const remaining = deadline - Date.now();
      if (remaining <= 0) throw Error("Offline installation timed out");
      await cache.put(url, assetResponse(await fetchVerified(url, metadata, Math.min(45000, remaining))));
    }
    await cache.put(manifestUrl, new Response(body, { headers: { "Content-Type": "application/json" } }));
  } catch (error) {
    if (!existed) await caches.delete(cacheName);
    throw error;
  }
})()));

self.addEventListener("activate", event => event.waitUntil((async () => {
  const entries = await activeEntries(await caches.open(cacheName));
  const retained = new Set([...entries.values()].filter(item => item.group !== "core").map(item => item.key));
  const optional = await caches.open(optionalCache);
  for (const request of await optional.keys()) {
    if (!retained.has(request.url)) await optional.delete(request);
  }
  for (const name of await caches.keys()) {
    if (!name.startsWith(prefix) || name === cacheName) continue;
    // PIECE 2 kept the model and full font in the version-specific shell.
    // Keep unchanged verified downloads usable when upgrading while offline.
    if (digestPattern.test(name.slice(prefix.length))) {
      const legacy = await caches.open(name);
      for (const [url, entry] of entries) {
        if (!["vision", "font", "notices"].includes(entry.group) ||
            new URL(entry.key).searchParams.has("policy-version") || await optional.match(entry.key)) continue;
        const old = await legacy.match(url);
        if (!old) continue;
        try {
          const body = await readBounded(old, entry.size);
          if (body.length === entry.size && await sha256(body) === entry.hash) {
            await optional.put(entry.key, new Response(body, { headers: old.headers }));
          }
        } catch {
          // A changed optional asset can be prepared again by the user.
        }
      }
    }
    await caches.delete(name);
  }
  await self.clients.claim();
})()));

// Multiple tabs and simultaneous first-use requests share one verified download.
const pending = new Map();
async function ensureAsset(url, entry, cache) {
  const key = entry.group === "core" ? url : entry.key;
  let task = pending.get(key);
  if (!task) {
    task = (async () => {
      if (await cache.match(key)) return {key};
      const verified = await fetchVerified(url, entry);
      try {
        await cache.put(key, assetResponse(verified));
        return {key};
      } catch (error) {
        if (error.name !== "QuotaExceededError") throw error;
        // Online features may use these verified bytes without making an
        // offline claim. The existing shell and user database are untouched.
        return {temporary: verified};
      }
    })().finally(() => pending.delete(key));
    pending.set(key, task);
  }
  return task;
}

self.addEventListener("message", event => {
  if (!event.ports[0] || !["prepare-vision", "prepare-offline", "offline-state"].includes(event.data)) return;
  event.waitUntil((async () => {
    const port = event.ports[0];
    try {
      const entries = await activeEntries(await caches.open(cacheName));
      const optional = await caches.open(optionalCache);
      const groups = event.data === "prepare-vision" ? ["vision"] : ["vision", "font", "notices"];
      let ready = true;
      for (const [url, entry] of entries) {
        if (!groups.includes(entry.group)) continue;
        if (event.data === "offline-state") {
          if (!await optional.match(entry.key)) { ready = false; break; }
        } else {
          if ((await ensureAsset(url, entry, optional)).temporary) {
            if (event.data === "prepare-offline") throw Error("Offline storage unavailable");
            ready = false;
            break;
          }
        }
      }
      port.postMessage({ ok: true, ready });
    } catch {
      port.postMessage({ ok: false });
    } finally {
      port.close();
    }
  })());
});

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET" || !request.url.startsWith(root.href)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    if (request.url === manifestUrl) {
      try {
        const { body } = await download(manifestUrl, maxManifestBytes, 12000);
        return new Response(body, { headers: { "Content-Type": "application/json" } });
      } catch {
        const saved = await cache.match(manifestUrl);
        return saved ? new Response(saved.body, {headers: {
          "Content-Type": "application/json",
          "X-BottleFlip-Cached": "1",
        }}) : Response.error();
      }
    }
    const url = new URL(request.url);
    url.search = "";
    if (request.mode === "navigate" && url.href === root.href) url.href = indexUrl;
    const entry = (await activeEntries(cache)).get(url.href);
    if (!entry) return Response.error();
    const destination = entry.group === "core" ? cache : await caches.open(optionalCache);
    const asset = await ensureAsset(url.href, entry, destination);
    if (asset.temporary) return assetResponse(asset.temporary);
    return (await destination.match(asset.key)) ?? Response.error();
  })());
});
