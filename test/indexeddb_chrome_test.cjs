const { spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } = require("node:fs");
const { createServer } = require("node:http");
const { dirname, join, relative, resolve, sep } = require("node:path");

const dart = process.argv[2];
const chrome = process.argv[3] || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const root = resolve(__dirname, "..");
const optionalVideo = process.env.BOTTLEFLIP_TEST_VIDEO;
const legacySchema = process.env.BOTTLEFLIP_TEST_IDB === '3' ? 3 : 1;
const entry = String.raw`
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import '../../test/support/indexeddb_browser.dart';
import '../../test/support/capture_browser.dart';
import '../../test/support/vision_browser.dart';

Future<void> main() async {
  var result = 'PASS: IndexedDB migration, legacy writer rejection, undo, camera quality, local recording and the shipped model on photos';
  try {
    final legacy = Uri.base.queryParameters['db'] == '3' ? 3 : 1;
    await verifyIndexedDbUpgrade(legacy);
    await verifyBrowserCapture();
    final recognized = await verifyBrowserVision();
    result = '$result (schema $legacy, $recognized/2 photos)';
    if (Uri.base.queryParameters['video'] == '1') {
      result = result + '\n' + await reviewPublicFlipVideo();
    }
  } catch (error, stack) {
    result = 'FAIL: $error\n$stack';
  }
  await web.window.fetch(
    '/done'.toJS, web.RequestInit(method: 'POST', body: result.toJS),
  ).toDart;
}
`;

async function run() {
  if (!dart) throw Error("Usage: node test/indexeddb_chrome_test.cjs <dart-executable> [chrome-executable]");
  const base = join(root, ".dart_tool");
  mkdirSync(base, { recursive: true });
  const scratch = mkdtempSync(join(base, "idb-regression-"));
  const env = { ...process.env, TEMP: scratch, TMP: scratch, TMPDIR: scratch };
  try {
    const source = join(scratch, "entry.dart");
    const bundle = join(scratch, "test.js");
    writeFileSync(source, entry);
    const compilation = spawnSync(dart, ["compile", "js", "--no-source-maps", "-O1", "-o", bundle, source],
      { cwd: root, env, stdio: "inherit", windowsHide: true });
    if (compilation.error || compilation.status !== 0) {
      throw compilation.error || Error("Could not compile the IndexedDB test");
    }
    await runInChrome(scratch, env, readFileSync(bundle));
  } finally {
    if (dirname(realpathSync(scratch)) === realpathSync(base)) {
      rmSync(scratch, { recursive: true, force: true, maxRetries: 3 });
    }
  }
}

async function runInChrome(scratch, env, bundle) {
  let complete;
  const result = new Promise(resolve => { complete = resolve; });
  const assets = new Map([
    ['/bottle-detector.js', ['web/bottle-detector.js', 'text/javascript']],
    ['/vision/vision_bundle.mjs', ['web/vision/vision_bundle.mjs', 'text/javascript']],
    ['/vision/wasm/vision_wasm_internal.js', ['web/vision/wasm/vision_wasm_internal.js', 'text/javascript']],
    ['/vision/wasm/vision_wasm_internal.wasm', ['web/vision/wasm/vision_wasm_internal.wasm', 'application/wasm']],
    ['/vision/efficientdet_lite0.tflite', ['web/vision/efficientdet_lite0.tflite', 'application/octet-stream']],
    ...['pet-photo-one.jpg', 'pet-photo-two.jpg'].map(name => ['/' + name, ['test/support/' + name, 'image/jpeg']]),
  ]);
  if (optionalVideo) {
    const chosen = resolve(root, optionalVideo);
    if (!chosen.startsWith(root + sep)) throw Error('The reference video must be inside the project');
    assets.set('/public-flip.webm', [relative(root, chosen), 'video/webm']);
  }
  const server = createServer((request, response) => {
    if (new URL(request.url, 'http://localhost').pathname === '/' && request.method === 'GET') {
      response.setHeader("Content-Type", "text/html; charset=utf-8");
      response.setHeader('Content-Security-Policy', "connect-src 'self'");
      response.end('<!doctype html><body><script src="/fixture.js"></script><script src="/bottle-detector.js"></script><script defer src="/test.js"></script></body>');
    } else if (assets.has(request.url) && request.method === 'GET') {
      const [path, type] = assets.get(request.url);
      response.setHeader('Content-Type', type);
      response.end(readFileSync(join(root, path)));
    } else if (request.url === "/fixture.js" && request.method === "GET") {
      response.setHeader("Content-Type", "text/javascript");
      response.end(`
        let denied = false, blockVideo = false;
        window.audioRequests = 0;
        window.denyTestCamera = value => denied = value;
        window.blockTestVideoStorage = value => blockVideo = value;
        const media = navigator.mediaDevices;
        const get = media.getUserMedia.bind(media);
        media.getUserMedia = constraints => {
          if (constraints.audio) window.audioRequests++;
          if (denied) return Promise.reject(new DOMException('Test denied camera access', 'NotAllowedError'));
          return get(constraints);
        };
        const add = IDBObjectStore.prototype.add;
        IDBObjectStore.prototype.add = function(...args) {
          if (blockVideo && this.name === 'recordings') {
            throw new DOMException('Injected camera storage failure', 'QuotaExceededError');
          }
          return add.apply(this, args);
        };
      `);
    } else if (request.url === "/test.js" && request.method === "GET") {
      response.setHeader("Content-Type", "text/javascript");
      response.end(bundle);
    } else if (request.url === "/done" && request.method === "POST") {
      let message = "";
      request.setEncoding("utf8");
      request.on("data", chunk => {
        if (message.length < 16384) message += chunk;
      });
      request.on("end", () => {
        response.end("OK");
        complete(message);
      });
    } else {
      response.writeHead(404).end();
    }
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const browser = spawn(chrome, [
    "--headless", "--disable-gpu", "--no-first-run", "--disable-background-networking",
    "--disable-component-update", "--disable-sync", "--no-default-browser-check",
    "--disable-extensions", "--no-proxy-server", "--remote-debugging-port=0",
    "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream",
    "--user-data-dir=" + join(scratch, "browser"), "http://127.0.0.1:" + server.address().port + "/?db=" + legacySchema + (optionalVideo ? "&video=1" : ""),
  ], { env, stdio: "ignore", windowsHide: true });
  const exited = new Promise(resolve => browser.on("close", resolve));
  browser.on("error", error => complete("FAIL: " + error.message));
  browser.on("exit", code => complete("FAIL: Chrome exited early, code " + code));
  const timer = setTimeout(() => complete("FAIL: IndexedDB test timed out"), optionalVideo ? 60000 : 30000);
  try {
    const message = await result;
    if (!message.startsWith("PASS:")) throw Error(message);
    console.log(message);
  } finally {
    clearTimeout(timer);
    browser.kill();
    server.closeAllConnections();
    server.close();
    await exited;
  }
}

run().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
