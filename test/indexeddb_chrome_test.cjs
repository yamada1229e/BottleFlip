const { spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync } = require("node:fs");
const { createServer } = require("node:http");
const { dirname, extname, join, relative, resolve, sep } = require("node:path");

const dart = process.argv[2];
const chrome = process.argv[3] || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const root = resolve(__dirname, "..");
const optionalVideo = process.env.BOTTLEFLIP_TEST_VIDEO;
const largeArchive = process.env.BOTTLEFLIP_TEST_LARGE === "1";
const requestedSchema = Number(process.env.BOTTLEFLIP_TEST_IDB || 1);
const legacySchema = [1, 3, 4, 5, 6].includes(requestedSchema) ? requestedSchema : 1;
const entry = String.raw`
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import '../../test/support/indexeddb_browser.dart';
import '../../test/support/capture_browser.dart';
import '../../test/support/vision_browser.dart';
import '../../test/support/remediation_browser.dart';
import '../../test/support/media_security_browser.dart';

Future<void> phase(String label) async {
  await web.window.fetch('/phase'.toJS, web.RequestInit(method: 'POST', body: label.toJS)).toDart;
}

Future<void> main() async {
  if (Uri.base.queryParameters['mediaPeer'] == '1') {
    installMediaPeer();
    return;
  }
  var result = 'PASS: IndexedDB migration, legacy writer rejection, undo, camera quality, local recording and the shipped model on photos';
  try {
    final legacy = int.parse(Uri.base.queryParameters['db'] ?? '1');
    await phase('migration');
    await verifyIndexedDbUpgrade(legacy);
    await phase('camera and recording');
    final videoFormat = await verifyBrowserCapture();
    await phase('inference');
    final recognized = await verifyBrowserVision();
    result = '$result (schema $legacy, $recognized/2 photos, $videoFormat)';
    await phase('restore after a quota error');
    final large = Uri.base.queryParameters['large'] == '1';
    await verifySegmentedRestore(large: large);
    await phase('damaged recordings and receipts');
    await verifyMediaRepair();
    await verifyBackupExport();
    await phase('recording ownership in two tabs');
    await verifyMediaOwnership();
    result = result + '\\nPASS: two-tab recording ownership, revision conflicts and individual recovery/deletion';
    result = result + '\nPASS: segmented restore/undo after a quota error, broken metadata isolation, video credits, file picker outcomes (large: $large)';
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
      rmSync(scratch, { recursive: true, force: true, maxRetries: 15, retryDelay: 300 });
    }
  }
}

async function runInChrome(scratch, env, bundle) {
  let complete, phase = 'startup';
  const result = new Promise(resolve => { complete = resolve; });
  const assets = new Map([
    ['/bottle-detector.js', ['web/bottle-detector.js', 'text/javascript']],
    ['/bottle-inference-worker.js', ['web/bottle-inference-worker.js', 'text/javascript']],
    ['/bottle-inference-frame.html', ['web/bottle-inference-frame.html', 'text/html']],
    ['/vision/vision_bundle.mjs', ['web/vision/vision_bundle.mjs', 'text/javascript']],
    ['/vision/wasm/vision_wasm_internal.js', ['web/vision/wasm/vision_wasm_internal.js', 'text/javascript']],
    ['/vision/wasm/vision_wasm_internal.wasm', ['web/vision/wasm/vision_wasm_internal.wasm', 'application/wasm']],
    ['/vision/efficientdet_lite0.tflite', ['web/vision/efficientdet_lite0.tflite', 'application/octet-stream']],
    ...['pet-photo-one.jpg', 'pet-photo-two.jpg'].map(name => ['/' + name, ['test/support/' + name, 'image/jpeg']]),
  ]);
  if (optionalVideo) {
    const chosen = realpathSync(resolve(root, optionalVideo));
    const type = new Map([['.webm', 'video/webm'], ['.mp4', 'video/mp4']])
      .get(extname(chosen).toLowerCase());
    if (!chosen.startsWith(realpathSync(root) + sep) || !type) {
      throw Error('Choose a WebM or MP4 evaluation clip inside the project');
    }
    const info = statSync(chosen);
    if (!info.isFile() || info.size > 32 * 1024 * 1024) {
      throw Error('Use one short evaluation clip up to 32 MiB');
    }
    assets.set('/evaluation-clip', [relative(root, chosen), type]);
  }
  const server = createServer((request, response) => {
    if (new URL(request.url, 'http://localhost').pathname === '/' && request.method === 'GET') {
      response.setHeader("Content-Type", "text/html; charset=utf-8");
      response.setHeader('Content-Security-Policy', "connect-src 'self' blob:");
      response.end('<!doctype html><body><script src="/fixture.js"></script><script src="/bottle-detector.js"></script><script defer src="/test.js"></script></body>');
    } else if (assets.has(request.url) && request.method === 'GET') {
      const [path, type] = assets.get(request.url);
      response.setHeader('Content-Type', type);
      response.end(readFileSync(join(root, path)));
    } else if (request.url === "/fixture.js" && request.method === "GET") {
      response.setHeader("Content-Type", "text/javascript");
      response.end(`
        let denied = false, blockVideo = false, blockParts = false, held, segments = -1;
        window.snapshotFailureAfter = successfulChunks => { segments = successfulChunks; };
        window.configureTestBackupPicker = scenario => {
          window.writtenTestBackupBytes = 0;
          window.showSaveFilePicker = scenario === 'download' ? undefined : async () => {
            if (scenario === 'cancel') throw new DOMException('Test cancelled', 'AbortError');
            return {createWritable: async () => ({
              write: async chunk => { window.writtenTestBackupBytes += chunk.byteLength; },
              close: async () => {},
              abort: async () => {},
            })};
          };
        };
        window.holdTestCamera = () => { held = {}; };
        window.testCameraWaiting = () => Boolean(held?.release);
        window.releaseTestCamera = () => held?.release?.();
        window.testLateCameraReleased = () =>
          held?.stream?.getTracks().every(track => track.readyState === 'ended') ?? false;
        window.audioRequests = 0;
        window.denyTestCamera = value => denied = value;
        window.blockTestVideoStorage = value => blockVideo = value;
        window.blockTestPartStorage = value => blockParts = value;
        const media = navigator.mediaDevices;
        const get = media.getUserMedia.bind(media);
        let cameraStream, microphoneStream;
        window.disconnectFixtureCamera = () => {
          const track = cameraStream.getVideoTracks()[0];
          track.stop();
          track.dispatchEvent(new Event('ended'));
        };
        window.fixtureMicrophoneReleased = () =>
          microphoneStream?.getAudioTracks().every(track => track.readyState === 'ended') ?? false;
        media.getUserMedia = constraints => {
          if (constraints.audio) window.audioRequests++;
          if (denied) return Promise.reject(new DOMException('Test denied camera access', 'NotAllowedError'));
          if (held && !held.release) {
            const request = held;
            return new Promise((resolve, reject) => {
              request.release = () => get(constraints).then(stream => {
                request.stream = stream;
                resolve(stream);
              }, reject);
            });
          }
          return get(constraints).then(stream => {
            if (constraints.video) cameraStream = stream;
            if (constraints.audio) microphoneStream = stream;
            return stream;
          });
        };
        const add = IDBObjectStore.prototype.add;
        IDBObjectStore.prototype.add = function(...args) {
          if (this.name === 'snapshotSegments' && segments >= 0 && segments-- === 0) {
            throw new DOMException('Injected snapshot storage failure', 'QuotaExceededError');
          }
          if ((blockVideo && this.name === 'recordings') ||
              (blockParts && this.name === 'recordingParts')) {
            throw new DOMException('Injected camera storage failure', 'QuotaExceededError');
          }
          return add.apply(this, args);
        };
      `);
    } else if (request.url === "/test.js" && request.method === "GET") {
      response.setHeader("Content-Type", "text/javascript");
      response.end(bundle);
    } else if (request.url === "/phase" && request.method === "POST") {
      request.setEncoding("utf8");
      request.once("data", label => { phase = label.slice(0, 80); });
      request.on("end", () => response.end("OK"));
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
    "--disable-extensions", "--disable-popup-blocking", "--no-proxy-server", "--remote-debugging-port=0",
    "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream",
    "--user-data-dir=" + join(scratch, "browser"), "http://127.0.0.1:" + server.address().port + "/?db=" + legacySchema + (optionalVideo ? "&video=1" : "") + (largeArchive ? "&large=1" : ""),
  ], { env, stdio: "ignore", windowsHide: true });
  const exited = new Promise(resolve => browser.on("close", resolve));
  browser.on("error", error => complete("FAIL: " + error.message));
  browser.on("exit", code => complete("FAIL: Chrome exited early, code " + code));
  const timer = setTimeout(() => complete("FAIL: IndexedDB test timed out during " + phase), optionalVideo || largeArchive ? 120000 : 60000);
  try {
    const message = await result;
    if (!message.startsWith("PASS:")) throw Error(message);
    console.log(message);
  } finally {
    clearTimeout(timer);
    // Let Chrome flush IndexedDB and release profile files on Windows.
    try {
      const portFile = join(scratch, 'browser', 'DevToolsActivePort');
      const [port, endpoint] = readFileSync(portFile, 'utf8').trim().split(/\r?\n/);
      const socket = new WebSocket('ws://127.0.0.1:' + Number(port) + endpoint);
      await once(socket, 'open', {signal: AbortSignal.timeout(3000)});
      socket.send(JSON.stringify({id: 1, method: 'Browser.close'}));
    } catch { browser.kill(); }
    const fallback = setTimeout(() => browser.kill(), 5000);
    fallback.unref();
    server.closeAllConnections();
    server.close();
    await exited;
    clearTimeout(fallback);
  }
}

run().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
