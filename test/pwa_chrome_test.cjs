const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } = require("node:fs");
const { createServer } = require("node:http");
const { dirname, extname, join, resolve, sep } = require("node:path");
const assert = require("node:assert/strict");

const project = resolve(__dirname, "..");
const build = resolve(project, process.argv[2] || "build/web");
const chrome = process.argv[3] || "C:/Program Files/Google/Chrome/Application/chrome.exe";
const base = join(project, ".dart_tool");
const mimeTypes = new Map([
  [".html", "text/html"], [".js", "text/javascript"], [".mjs", "text/javascript"],
  [".wasm", "application/wasm"], [".json", "application/json"], [".png", "image/png"],
  [".svg", "image/svg+xml"], [".otf", "font/otf"], [".ttf", "font/ttf"],
]);
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

async function waitUntil(action, description, timeout = 25000) {
  const limit = Date.now() + timeout;
  let lastError;
  while (Date.now() < limit) {
    try {
      const result = await action();
      if (result) return result;
    } catch (error) {
      lastError = error;
    }
    await pause(200);
  }
  throw Error(description + (lastError ? ": " + lastError.message : ""));
}

function connect(socket) {
  let sequence = 0;
  const pending = new Map();
  const outbound = [];
  socket.addEventListener("message", ({data}) => {
    const reply = JSON.parse(data);
    if (reply.method === "Network.requestWillBeSent") {
      outbound.push(reply.params.request.url);
    }
    if (pending.has(reply.id)) pending.get(reply.id)(reply);
  });
  function send(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = ++sequence;
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(Error(method + " timed out"));
      }, 30000);
      pending.set(id, reply => {
        clearTimeout(timer);
        pending.delete(id);
        if (reply.error) reject(Error(reply.error.message));
        else resolve(reply.result);
      });
      socket.send(JSON.stringify({id, method, params}));
    });
  }
  const evaluate = async expression => {
    const reply = await send("Runtime.evaluate", {expression, awaitPromise: true, returnByValue: true});
    if (reply.exceptionDetails) throw Error(reply.result.description || reply.exceptionDetails.text);
    return reply.result.value;
  };
  return {send, evaluate, outbound};
}

async function clickLabel(devtools, label) {
  const find = async () => {
    const tree = await devtools.send("Accessibility.getFullAXTree");
    const matching = tree.nodes.filter(node => !node.ignored && node.backendDOMNodeId &&
      String(node.name?.value || "").includes(label));
    return matching.find(node => ["button", "link"].includes(node.role?.value)) ||
      matching.find(node => node.role?.value !== "StaticText");
  };
  const node = await waitUntil(find, "Missing accessible control " + label, 12000);
  const remote = await devtools.send("DOM.resolveNode", {backendNodeId:node.backendDOMNodeId});
  await devtools.send("Runtime.callFunctionOn", {
    objectId: remote.object.objectId,
    functionDeclaration: "function () { this.click(); }",
  });
}

async function run() {
  assert.ok(build.startsWith(project + sep), "Use a build directory inside the project");
  const manifest = readFileSync(join(build, "precache_manifest.json"));
  const parsed = JSON.parse(manifest);
  assert.equal(parsed.version, 2, "Run the full SHA-256 release verification first");
  const cached = new Set(parsed.entries.map(entry => entry.url));
  for (const asset of ["bottle-detector.js", "pwa-controls.js", "vision/vision_bundle.mjs",
    "bottle-inference-worker.js", "bottle-inference-frame.html", "vision/efficientdet_lite0.tflite", "vision/wasm/vision_wasm_internal.js",
    "vision/wasm/vision_wasm_internal.wasm"]) {
    assert.ok(cached.has(asset), "Asset is missing from the offline manifest: " + asset);
  }

  let online = true, secondBuild = false, failNextUpdate = false, blockBootstrap = true;
  const paths = [];
  mkdirSync(base, {recursive: true});
  const scratch = mkdtempSync(join(base, "pwa-regression-"));
  const server = createServer((request, response) => {
    if (!online) return response.writeHead(503).end();
    try {
      const path = new URL(request.url, "http://localhost").pathname;
      paths.push(path);
      if (blockBootstrap && path === "/flutter_bootstrap.js") return response.writeHead(503).end();
      if (failNextUpdate && path === "/index.html") return response.writeHead(503).end();
      const file = resolve(build, "." + (path === "/" ? "/index.html" : path));
      if (!file.startsWith(build + sep)) return response.writeHead(403).end();
      response.setHeader("Content-Type", mimeTypes.get(extname(file)) || "application/octet-stream");
      response.end(path === "/precache_manifest.json" && secondBuild
        ? Buffer.concat([manifest, Buffer.from("\n")])
        : readFileSync(file));
    } catch {
      response.writeHead(404).end();
    }
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  const browser = spawn(chrome, [
    "--headless", "--no-first-run", "--disable-background-networking",
    "--disable-component-update", "--disable-sync", "--disable-extensions",
    "--no-proxy-server", "--remote-debugging-port=0", "--disable-gpu",
    "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream",
    "--window-size=1150,1024", "--user-data-dir=" + scratch, origin,
  ], {env: {...process.env, TEMP:scratch, TMP:scratch, TMPDIR:scratch}, stdio:"ignore", windowsHide:true});
  const exited = new Promise(resolve => browser.on("close", resolve));
  let socket;
  try {
    const target = await waitUntil(async () => {
      const port = readFileSync(join(scratch, "DevToolsActivePort"), "utf8").split(/\r?\n/)[0];
      const tabs = await (await fetch("http://127.0.0.1:" + port + "/json/list")).json();
      return tabs.find(tab => tab.url.startsWith(origin));
    }, "Chrome did not start");
    socket = new WebSocket(target.webSocketDebuggerUrl);
    await new Promise((resolve, reject) => {
      socket.addEventListener("open", resolve, {once:true});
      socket.addEventListener("error", reject, {once:true});
    });
    const devtools = connect(socket);
    const {send, evaluate, outbound} = devtools;
    await send("Page.enable");
    await send("Network.enable");
    await send("Page.addScriptToEvaluateOnNewDocument", {source: `
      window.bfFindDeep = function(selector, root = document) {
        return [...root.querySelectorAll(selector), ...Array.from(root.querySelectorAll('*'))
          .flatMap(node => node.shadowRoot ? window.bfFindDeep(selector, node.shadowRoot) : [])];
      };
      const original = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      window.cameraRequests = [];
      window.inferenceWorkers = {started: 0, released: 0};
      const BrowserWorker = window.Worker;
      window.Worker = class extends BrowserWorker {
        constructor(url, options) {
          super(url, options);
          this.isBottleWorker = String(url).endsWith('/bottle-inference-worker.js');
          if (this.isBottleWorker) window.inferenceWorkers.started++;
        }
        terminate() {
          if (this.isBottleWorker) window.inferenceWorkers.released++;
          return super.terminate();
        }
      };
      navigator.mediaDevices.getUserMedia = async spec => {
        const stream = await original(spec);
        window.cameraRequests.push({spec, stream});
        return stream;
      };
    `});
    await waitUntil(() => evaluate("document.querySelector('#startup-retry')?.hidden === false"),
      "An unavailable Flutter engine did not expose manual retry");
    const startupOrigin = await evaluate("performance.timeOrigin");
    await pause(300);
    assert.equal(await evaluate("performance.timeOrigin"), startupOrigin, "Splash reloaded without user action");
    blockBootstrap = false;
    await evaluate("document.querySelector('#startup-retry').click()");
    const ready = () => evaluate("Boolean(document.querySelector('flutter-view')) && !document.querySelector('#bottleflip-splash') && Boolean(navigator.serviceWorker.controller)");
    await waitUntil(ready, "Flutter, splash removal or service worker failed");
    assert.ok(paths.every(path => !path.startsWith("/vision/") && !path.includes("bottle-inference")),
      "Home started an unnecessary AI download");
    const shell = await evaluate(`(async () => {
      const names = await caches.keys();
      const key = names.find(name => name.startsWith("bottleflip:"));
      const paths = (await (await caches.open(key)).keys()).map(request => new URL(request.url).pathname);
      return paths.filter(path => path.startsWith("/canvaskit/"));
    })()`);
    assert.equal(shell.length, 2, "Offline home must cache one engine and its loader");
    assert.equal(await evaluate("window.inferenceWorkers.started"), 0, "Home initialized inference");
    const appManifest = await evaluate("fetch('manifest.json').then(r => r.json())");
    assert.equal(appManifest.display, "standalone");
    assert.equal(appManifest.name, "BottleFlip");
    assert.ok(appManifest.icons.some(icon => icon.sizes === "192x192"));
    await evaluate("window.bfFindDeep('flt-semantics-placeholder')[0]?.click()");
    await waitUntil(() => evaluate("window.bfFindDeep('flt-semantics').length > 0"), "Could not enable the accessibility tree");
    await clickLabel(devtools, "計測と録画");
    await clickLabel(devtools, "計測を開始");
    const readSession = async () => await evaluate(`new Promise((resolve, reject) => {
      const request = indexedDB.open('bottleflip');
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const db = request.result;
        const read = db.transaction('snapshots').objectStore('snapshots').get('data');
        read.onsuccess = () => {
          const value = read.result;
          db.close();
          resolve(typeof value === 'string' ? JSON.parse(value).sessions?.at(-1) : null);
        };
        read.onerror = () => { db.close(); reject(read.error); };
      };
    })`);
    const session = await waitUntil(readSession, "The real app did not save a camera-only session");
    assert.equal(session.preference, "automatic");
    assert.equal(session.changes[0].mode, "camera");
    const settings = await evaluate(`(() => {
      const {spec, stream} = window.cameraRequests.find(item => item.spec.video);
      return {requested: spec.video, actual: stream.getVideoTracks()[0].getSettings()};
    })()`);
    assert.equal(settings.requested.width.ideal, 1920);
    assert.equal(settings.requested.height.ideal, 1080);
    assert.equal(settings.requested.frameRate.ideal, 60);
    const before = await evaluate("window.sessionCookie = String(performance.timeOrigin)");
    secondBuild = true;
    failNextUpdate = true;
    await evaluate("window.bottleFlipCheckUpdate(true)");
    await waitUntil(() => evaluate("window.bottleFlipPwaState().offlineIssue"), "Failed update was not reported");
    assert.equal(await evaluate("window.sessionCookie"), before, "A failed update reloaded the app");
    assert.equal((await readSession()).reason, null, "A failed update stopped measurement");
    failNextUpdate = false;
    await evaluate("window.bottleFlipCheckUpdate(true)");
    await waitUntil(() => evaluate("window.bottleFlipPwaState().updateReady"), "PWA update was not detected");
    assert.equal(await evaluate("window.sessionCookie"), before, "PWA reloaded during measurement");
    assert.equal((await readSession()).reason, null, "PWA interrupted measurement");
    await clickLabel(devtools, "計測を終了");
    await waitUntil(async () => (await readSession())?.reason === "stopped", "Could not end the session");
    const inferenceReleased = () => evaluate(`inferenceWorkers.started === inferenceWorkers.released &&
      !document.querySelector('iframe[src*="bottle-inference-frame.html"]')`);
    assert.equal(await inferenceReleased(), true, "The session retained its inference runtime");
    let previous = session.id;
    for (let i = 0; i < 2; i++) {
      await clickLabel(devtools, "計測を開始");
      const restarted = await waitUntil(async () => {
        const value = await readSession();
        return value?.id !== previous && value?.reason == null &&
          value?.changes[0].mode === "camera" ? value : null;
      }, "Could not restart the camera session");
      previous = restarted.id;
      await clickLabel(devtools, "計測を終了");
      await waitUntil(async () => (await readSession())?.reason === "stopped", "Could not end repeated session");
      assert.equal(await inferenceReleased(), true, "Repeated sessions retained inference");
    }
    online = false;
    await send("Page.reload");
    await pause(300);
    await waitUntil(ready, "Could not reopen while the server was offline");
    assert.equal(await evaluate("window.bottleFlipPrepareDetector()"), true);
    assert.equal(outbound.filter(url => /^https?:/.test(url) && !url.startsWith(origin + "/")).length, 0,
      "The app requested a resource outside the test origin");
    console.log("PASS: lazy shell (one renderer, no AI requests), verified offline model, repeated camera-only sessions and release, failed update recovery and waiting update during measurement");
    console.log("Chrome test camera actual stream:", settings.actual.width, "×", settings.actual.height, "@", settings.actual.frameRate, "fps");
  } finally {
    socket?.close();
    // Close the browser normally so Chromium can flush its temporary databases.
    try {
      const [port, endpoint] = readFileSync(join(scratch, "DevToolsActivePort"), "utf8")
        .trim().split(/\r?\n/);
      const endpointSocket = new WebSocket("ws://127.0.0.1:" + Number(port) + endpoint);
      await once(endpointSocket, "open", {signal: AbortSignal.timeout(3000)});
      endpointSocket.send(JSON.stringify({id: 1, method: "Browser.close"}));
    } catch {
      browser.kill();
    }
    const stop = setTimeout(() => browser.kill(), 5000);
    stop.unref();
    server.closeAllConnections();
    server.close();
    await exited;
    clearTimeout(stop);
    if (dirname(realpathSync(scratch)) === realpathSync(base)) {
      rmSync(scratch, {recursive:true, force:true, maxRetries:15, retryDelay:300});
    }
  }
}

run().catch(error => {console.error(error.message); process.exitCode = 1;});
