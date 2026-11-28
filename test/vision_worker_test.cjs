const test = require("node:test");
const assert = require("node:assert/strict");
const {readFileSync} = require("node:fs");
const {join} = require("node:path");
const vm = require("node:vm");
const bridge = readFileSync(join(__dirname, "../web/bottle-detector.js"), "utf8");

function fixture({fallback = false, cache} = {}) {
  const workers = [], frames = [];
  class Worker {
    constructor(url) { this.url = url; workers.push(this); }
    postMessage(data) { this.sent = data; }
    reply(value, extra = {}) {
      this.onmessage({data: {id: this.sent.id, value, ...extra}});
    }
    terminate() { this.terminated = true; }
  }
  const root = {
    URL, setTimeout, clearTimeout, Uint8Array, ArrayBuffer,
    Worker: fallback ? undefined : Worker, OffscreenCanvas: function () {},
    bottleFlipCacheVision: cache,
    document: {
      baseURI: "https://unit.invalid/app/",
      createElement() {
        const frame = {
          contentWindow: {bottleFlipFrameDetector: {prepare: async () => true, detect: async () => []}},
          remove() { this.removed = true; },
        };
        frames.push(frame);
        return frame;
      },
      body: {append(frame) { queueMicrotask(() => frame.onload()); }},
    },
  };
  vm.runInNewContext(bridge, root);
  return {root, workers, frames};
}
const flush = () => new Promise(resolve => setImmediate(resolve));

test("preview/home loads no worker; preparation coalesces and release rejects an active frame", async () => {
  const {root, workers} = fixture();
  assert.equal(workers.length, 0);
  const a = root.bottleFlipPrepareDetector(), b = root.bottleFlipPrepareDetector();
  await flush();
  assert.equal(workers.length, 1);
  assert.equal(workers[0].url.href, "https://unit.invalid/app/bottle-inference-worker.js");
  workers[0].reply(true);
  await Promise.all([a, b]);
  const detecting = root.bottleFlipDetectBottles(new Uint8Array(16), 2, 2);
  await flush();
  await assert.rejects(root.bottleFlipDetectBottles(new Uint8Array(16), 2, 2), /busy/);
  root.bottleFlipReleaseDetector();
  await assert.rejects(detecting, /stopped/);
  assert.equal(workers[0].terminated, true);
  const restarted = root.bottleFlipPrepareDetector();
  await flush();
  workers[0].reply("late");
  workers[1].reply(true);
  assert.equal(await restarted, true);
  root.bottleFlipReleaseDetector();
});

test("canceling a pending cache operation cannot resurrect inference", async () => {
  let complete;
  const {root, workers} = fixture({cache: () => new Promise(resolve => { complete = resolve; })});
  const start = root.bottleFlipPrepareDetector();
  root.bottleFlipReleaseDetector();
  complete();
  await assert.rejects(start, /stopped/);
  assert.equal(workers.length, 0);
});

test("unsupported worker graphics use a same-origin removable frame; integrity failure does not retry in it", async () => {
  const {root, workers, frames} = fixture();
  const pending = root.bottleFlipPrepareDetector();
  await flush();
  workers[0].reply(undefined, {unsupported: true});
  await pending;
  assert.equal(workers[0].terminated, true);
  assert.equal(frames[0].src.href, "https://unit.invalid/app/bottle-inference-frame.html");
  root.bottleFlipReleaseDetector();
  assert.equal(frames[0].removed, true);
  const failed = root.bottleFlipPrepareDetector();
  await flush();
  workers[1].reply(undefined, {failed: true});
  await assert.rejects(failed, /failed/);
  assert.equal(frames.length, 1);
  assert.equal(workers[1].terminated, true);
});
