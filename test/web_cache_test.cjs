const assert = require("node:assert/strict");
const { createHash, webcrypto } = require("node:crypto");
const { readFileSync } = require("node:fs");
const { test } = require("node:test");
const { runInNewContext } = require("node:vm");

const source = readFileSync(require("node:path").join(__dirname, "../web/bottleflip-worker.js"), "utf8");
const root = "https://example.test/bottleflip/";
const previous = "bottleflip:" + root + ":previous-version";
const digest = body => createHash("sha256").update(body).digest("hex");

function worker({ asset = "page", changeManifest = false, badEntry = false } = {}) {
  const entries = [
    { url: "index.html", hash: digest("page"), size: 4 },
    { url: "flutter_bootstrap.js", hash: digest("boot"), size: 4 },
  ];
  if (badEntry) entries.push({ url: "../outside.js", hash: digest("test"), size: 4 });
  const manifest = JSON.stringify({ version: 2, entries });
  const name = "bottleflip:" + root + ":" + digest(manifest);
  const stores = new Map([[previous, new Map()]]);
  const listeners = {};
  const requests = [];
  let online = true;
  const self = {
    registration: { scope: root },
    location: { href: root + "bottleflip-worker.js?version=" + digest(manifest) },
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
        put: async (url, response) => entries.set(url, response),
        match: async url => entries.get(url)?.clone(),
      };
    },
  };
  async function fetch(input) {
    const href = typeof input === "string" ? input : input.url;
    requests.push(href);
    if (!online) throw new Error("offline");
    switch (href) {
      case root + "index.html": return new Response(asset);
      case root + "flutter_bootstrap.js": return new Response("boot");
      case root + "precache_manifest.json":
        return new Response(changeManifest ? manifest + " " : manifest);
      default: throw new Error("unexpected request");
    }
  }
  runInNewContext(source, { self, caches, fetch, crypto: webcrypto, Headers, Response, TextDecoder, URL });
  return {
    stores,
    requests,
    name,
    install: () => new Promise(resolve => listeners.install({ waitUntil: resolve })),
    activate: () => new Promise(resolve => listeners.activate({ waitUntil: resolve })),
    offline() { online = false; },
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
