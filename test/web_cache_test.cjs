const assert = require("node:assert/strict");
const { createHash, webcrypto } = require("node:crypto");
const { readFileSync } = require("node:fs");
const { test } = require("node:test");
const { runInNewContext } = require("node:vm");

const source = readFileSync(require("node:path").join(__dirname, "../web/bottleflip-worker.js"), "utf8");
const root = "https://example.test/bottleflip/";
const previous = "bottleflip:" + root + ":previous-version";
const digest = body => createHash("sha256").update(body).digest("hex");

function worker({ asset = "page", changeManifest = false, badEntry = false, model = "data",
  quota = false, stalled = false, legacyRegistration = false, stores = new Map([[previous, new Map()]]),
  revision = 0, policy } = {}) {
  const entries = [
    { url: "index.html", hash: digest("page"), size: 4 },
    { url: "flutter_bootstrap.js", hash: digest("boot"), size: 4 },
    { url: "vision/model.tflite", hash: digest("data"), size: 4 },
    { url: "canvaskit/skwasm.wasm", hash: digest("wasm"), size: 4 },
    { url: "canvaskit/chromium/canvaskit.wasm", hash: digest("wasm"), size: 4 },
  ];
  if (badEntry) entries.push({ url: "../outside.js", hash: digest("test"), size: 4 });
  if (policy) entries.push({url: "vision/loader.mjs", hash: digest("code"), size: 4});
  const manifest = JSON.stringify({ version: 2, entries, revision, policy });
  const name = "bottleflip:" + root + ":" + digest(manifest) + ":full";
  const listeners = {};
  const requests = [];
  let online = true;
  const self = {
    registration: { scope: root },
    location: { href: root + "bottleflip-worker.js?version=" + digest(manifest) + (legacyRegistration ? "" : "&renderer=full") },
    clients: { claim: async () => {} },
    addEventListener(type, listener) { listeners[type] = listener; },
  };
  const caches = {
    has: async key => stores.has(key),
    delete: async key => stores.delete(key),
    keys: async () => [...stores.keys()],
    async open(key) {
      if (!stores.has(key)) stores.set(key, new Map());
      const entries = stores.get(key);
      return {
        put: async (url, response) => {
          if (quota && url.includes("model.tflite")) throw Object.assign(Error("quota"), {name: "QuotaExceededError"});
          entries.set(url, response);
        },
        keys: async () => [...entries.keys()].map(url => ({url})),
        delete: async request => entries.delete(request.url),
        match: async url => entries.get(url)?.clone(),
      };
    },
  };
  async function fetch(input, options) {
    const href = typeof input === "string" ? input : input.url;
    requests.push(href);
    if (!online) throw new Error("offline");
    if (stalled) return new Promise((_, reject) => options.signal.addEventListener("abort", () => reject(Error("stalled"))));
    switch (href) {
      case root + "canvaskit/chromium/canvaskit.wasm": return new Response("wasm");
      case root + "vision/model.tflite": return new Response(model);
      case root + "vision/loader.mjs": return new Response("code", {headers: {"X-Test-Policy": policy}});
      case root + "index.html": return new Response(asset, {headers: {
        "Content-Security-Policy": "connect-src 'self'", "Permissions-Policy": "geolocation=()",
        "X-Content-Type-Options": "nosniff", "Content-Encoding": "gzip",
      }});
      case root + "flutter_bootstrap.js": return new Response("boot");
      case root + "precache_manifest.json":
        return new Response(changeManifest ? manifest + " " : manifest);
      default: throw new Error("unexpected request");
    }
  }
  runInNewContext(source, { self, caches, fetch, crypto: webcrypto, Headers, Response, TextDecoder, URL,
    AbortController, clearTimeout, setTimeout: stalled ? (f) => setTimeout(f, 1) : setTimeout });
  return {
    stores,
    requests,
    name,
    install: () => new Promise(resolve => listeners.install({ waitUntil: resolve })),
    activate: () => new Promise(resolve => listeners.activate({ waitUntil: resolve })),
    offline() { online = false; },
    request: path => new Promise(resolve => listeners.fetch({
      request: { method: "GET", url: root + path, mode: "cors" }, respondWith: resolve,
    })),
    async command(data) {
      let result;
      await new Promise(resolve => listeners.message({ data, waitUntil: resolve,
        ports: [{ postMessage: message => { result = message; }, close: () => {} }] }));
      return result;
    },
    navigate: () => new Promise(resolve => listeners.fetch({
      request: { method: "GET", url: root + "?offline=1", mode: "navigate" },
      respondWith: resolve,
    })),
  };
}

test("installs verified bytes and serves the active page offline", async () => {
  const w = worker();
  await w.install();
  assert.ok(w.stores.has(previous));
  assert.equal(w.stores.get(w.name).size, 3);
  await w.activate();
  assert.ok(!w.stores.has(previous));
  w.offline();
  assert.equal(await (await w.navigate()).text(), "page");
  assert.equal((await w.request("precache_manifest.json")).headers.get("X-BottleFlip-Cached"), "1");
});

test("a changed manifest leaves the previous cache intact", async () => {
  const w = worker({ changeManifest: true });
  await assert.rejects(w.install(), /manifest changed/);
  assert.deepEqual([...w.stores.keys()], [previous]);
  assert.deepEqual(w.requests, [root + "precache_manifest.json"]);
});

test("a changed or oversized asset discards only the incomplete cache", async () => {
  for (const asset of ["swap", "oversized"]) {
    const w = worker({ asset });
    await assert.rejects(w.install(), /integrity check failed|too large/);
    assert.deepEqual([...w.stores.keys()], [previous]);
  }
});

test("unsafe precache paths are rejected before any asset is fetched", async () => {
  const w = worker({ badEntry: true });
  await assert.rejects(w.install(), /Invalid offline asset/);
  assert.deepEqual(w.requests, [root + "precache_manifest.json"]);
});

test("the shell installs without downloading unused renderers or AI", async () => {
  const w = worker();
  await w.install();
  await w.activate();
  assert.ok(w.requests.every(url => !url.includes("vision/") && !url.includes("canvaskit/")));
  assert.equal((await w.command("offline-state")).ready, false);
  const [a, b] = await Promise.all([w.request("vision/model.tflite"), w.request("vision/model.tflite")]);
  assert.equal(await a.text(), "data");
  assert.equal(await b.text(), "data");
  assert.equal(w.requests.filter(url => url.endsWith("model.tflite")).length, 1);
  w.offline();
  assert.equal((await w.command("prepare-vision")).ok, true);
  assert.equal(await (await w.request("vision/model.tflite")).text(), "data");
  assert.equal((await w.request("absent.js")).type, "error");
});

test("bad bytes and quota do not poison the lazy cache or prevent navigation", async () => {
  for (const opt of [{ model: "bad!" }, { quota: true }]) {
    const w = worker(opt);
    await w.install();
    await w.activate();
    assert.equal((await w.command("prepare-offline")).ok, false);
    assert.equal((await w.command("offline-state")).ready, false);
    w.offline();
    assert.equal(await (await w.navigate()).text(), "page");
  }
});

test("offline AI survives activation of a later shell with the same model", async () => {
  const prior = worker();
  await prior.install();
  await prior.activate();
  assert.equal((await prior.command("prepare-vision")).ok, true);
  const next = worker({ stores: prior.stores, revision: 1 });
  await next.install();
  assert.ok(next.stores.has(prior.name), "previous shell is retained while waiting");
  next.offline();
  await next.activate();
  assert.ok(!next.stores.has(prior.name));
  assert.equal(await (await next.request("vision/model.tflite")).text(), "data");
});

test("PIECE 2 verified model migrates from the old cache naming scheme", async () => {
  for (const legacyModel of ["data", "swap"]) {
    const oldName = "bottleflip:" + root + ":" + digest("old");
    const stores = new Map([[oldName, new Map([[root + "vision/model.tflite", new Response(legacyModel)]])]]);
    const w = worker({ stores });
    await w.install();
    w.offline();
    await w.activate();
    assert.equal((await w.command("offline-state")).ready, legacyModel === "data");
    assert.ok(!stores.has(oldName));
  }
});

test("stalled installation times out and preserves the existing version", async () => {
  const w = worker({stalled: true});
  await assert.rejects(w.install(), /stalled/);
  assert.deepEqual([...w.stores.keys()], [previous]);
});

test("startup watchdog exposes manual retry without reloading or touching app data", () => {
  const script = readFileSync(require("node:path").join(__dirname, "../web/startup.js"), "utf8");
  let deadline, firstFrame, retry, reloads = 0, cleared = 0;
  const button = {hidden: true, addEventListener: (_, fn) => { retry = fn; }};
  const progress = {hidden: false};
  const status = {textContent: ""};
  const splash = {isConnected: true, querySelector: () => progress, remove() { this.isConnected = false; }};
  const ids = {"bottleflip-splash": splash, "startup-retry": button, "startup-status": status,
    "flutter-bootstrap": {addEventListener() {}}};
  runInNewContext(script, {document: {getElementById: id => ids[id]}, navigator: {language: "ja"},
    location: {reload: () => reloads++}, setTimeout: f => { deadline = f; return 1; },
    clearTimeout: () => cleared++, window: {addEventListener: (type, f) => { if (type === "flutter-first-frame") firstFrame = f; }}});
  deadline();
  assert.equal(reloads, 0);
  assert.equal(button.hidden, false);
  assert.equal(progress.hidden, true);
  assert.match(status.textContent, /起動/);
  retry();
  assert.equal(reloads, 1);
  firstFrame();
  assert.equal(cleared, 1);
  assert.equal(splash.isConnected, false);
});

test("updates registered by a PIECE 2 tab keep the Chromium offline renderer", async () => {
  const w = worker({legacyRegistration: true});
  await w.install();
  w.offline();
  await w.activate();
  assert.equal(await (await w.request("canvaskit/chromium/canvaskit.wasm")).text(), "wasm");
});

test("cached documents keep publisher security policy headers after decoding", async () => {
  const w = worker();
  await w.install();
  await w.activate();
  w.offline();
  const {headers} = await w.navigate();
  assert.equal(headers.get("Content-Security-Policy"), "connect-src 'self'");
  assert.equal(headers.get("Permissions-Policy"), "geolocation=()");
  assert.equal(headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(headers.get("Content-Encoding"), null);
});

test("a new header policy refreshes executable asset headers and keeps model data", async () => {
  const before = worker({policy: digest("old-policy")});
  await before.install();
  await before.activate();
  assert.equal((await before.command("prepare-vision")).ready, true);
  const policy = digest("new-policy");
  const after = worker({stores: before.stores, policy});
  await after.install();
  await after.activate();
  assert.equal((await after.command("offline-state")).ready, false);
  const loader = await after.request("vision/loader.mjs");
  assert.equal(loader.headers.get("X-Test-Policy"), policy);
  assert.equal((await after.command("prepare-vision")).ready, true);
  assert.ok(!after.requests.includes(root + "vision/model.tflite"));
});

test("a full optional cache can use only hash-verified online bytes for AI", async () => {
  const w = worker({quota: true});
  await w.install();
  await w.activate();
  const vision = await w.command("prepare-vision");
  assert.equal(vision.ok, true);
  assert.equal(vision.ready, false);
  assert.equal(await (await w.request("vision/model.tflite")).text(), "data");
  w.offline();
  await assert.rejects(w.request("vision/model.tflite"), /offline/);
  assert.equal(await (await w.navigate()).text(), "page");
  const bad = worker({quota: true, model: "fake"});
  await bad.install();
  await bad.activate();
  await assert.rejects(bad.request("vision/model.tflite"), /integrity/);
});
