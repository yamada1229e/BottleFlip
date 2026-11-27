const { spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } = require("node:fs");
const { createServer } = require("node:http");
const { dirname, join, resolve } = require("node:path");

const dart = process.argv[2];
const chrome = process.argv[3] || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const root = resolve(__dirname, "..");
const entry = String.raw`
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import '../../test/support/indexeddb_browser.dart';
import '../../test/support/capture_browser.dart';

Future<void> main() async {
  var result = 'PASS: IndexedDB migration, legacy writer rejection, undo, camera permission and local recording';
  try {
    await verifyIndexedDbUpgrade();
    await verifyBrowserCapture();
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
  const server = createServer((request, response) => {
    if (request.url === "/" && request.method === "GET") {
      response.setHeader("Content-Type", "text/html; charset=utf-8");
      response.end('<!doctype html><body><script src="/fixture.js"></script><script defer src="/test.js"></script></body>');
    } else if (request.url === "/fixture.js" && request.method === "GET") {
      response.setHeader("Content-Type", "text/javascript");
      response.end("let denied = false; window.audioRequests = 0; window.denyTestCamera = value => denied = value; const media = navigator.mediaDevices; const get = media.getUserMedia.bind(media); media.getUserMedia = constraints => { if (constraints.audio) window.audioRequests++; if (denied) return Promise.reject(new DOMException('Test denied camera access', 'NotAllowedError')); return get(constraints); };");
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
    "--user-data-dir=" + join(scratch, "browser"), "http://127.0.0.1:" + server.address().port + "/",
  ], { env, stdio: "ignore", windowsHide: true });
  const exited = new Promise(resolve => browser.on("close", resolve));
  browser.on("error", error => complete("FAIL: " + error.message));
  browser.on("exit", code => complete("FAIL: Chrome exited early, code " + code));
  const timer = setTimeout(() => complete("FAIL: IndexedDB test timed out"), 30000);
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
