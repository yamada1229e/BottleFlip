// Local release screenshots. This uses a fresh profile and never opens the user's browser profile.
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const {once} = require('node:events');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const {connect, waitUntil, pause} = require('../test/support/chrome_cdp.cjs');

const root = path.resolve(__dirname, '..');
const build = path.resolve(root, process.argv[2] || 'build/web');
const scratch = fs.realpathSync(path.join(root, '.dart_tool'));
const output = path.join(scratch, 'mobile-screenshots');
const widths = [320, 360, 375, 390, 393, 412, 430, 768, 1024, 1280, 1920];
const cpuRate = Number(process.env.BOTTLEFLIP_TEST_CPU_RATE || 1);
if (!Number.isFinite(cpuRate) || cpuRate < 1 || cpuRate > 8) {
  throw Error('CPU emulation rate must be 1–8');
}
const mime = {'.wasm':'application/wasm', '.js':'text/javascript',
  '.mjs':'text/javascript', '.html':'text/html', '.json':'application/json',
  '.otf':'font/otf', '.png':'image/png', '.svg':'image/svg+xml'};
const assets = new Set();
if (!build.startsWith(path.join(root, 'build') + path.sep)) throw Error('Choose project build output.');
for (const name of ['index.html', 'flutter_bootstrap.js', 'precache_manifest.json']) {
  assert(fs.existsSync(path.join(build, name)), 'Missing release asset ' + name);
}

async function main() {
  fs.mkdirSync(output, {recursive:true});
  const profile = fs.mkdtempSync(path.join(scratch, 'mobile-layout-'));
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost').pathname;
    const file = path.resolve(build, '.' + (url === '/' ? '/index.html' : url));
    if (!file.startsWith(build + path.sep) || !fs.existsSync(file) ||
        !fs.statSync(file).isFile()) { res.writeHead(404).end(); return; }
    assets.add(url);
    res.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream');
    fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  const origin = 'http://127.0.0.1:' + server.address().port;
  const chrome = process.env.CHROME_EXECUTABLE || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
  const proc = spawn(chrome, ['--headless', '--disable-extensions', '--no-first-run',
    '--disable-background-networking', '--disable-component-update', '--disable-sync',
    '--no-proxy-server', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
    '--remote-debugging-port=0','--user-data-dir=' + profile,'about:blank'],
    {windowsHide:true,stdio:'ignore',env:{...process.env,TEMP:profile,TMP:profile,TMPDIR:profile}});
  const ended = once(proc, 'close');
  let socket;
  try {
    const port = await waitUntil(() => fs.readFileSync(path.join(profile, 'DevToolsActivePort'), 'utf8').split(/\r?\n/)[0], 'Chrome port');
    const tabs = await (await fetch('http://127.0.0.1:' + port + '/json/list')).json();
    socket = new WebSocket(tabs.find(row => row.type === 'page').webSocketDebuggerUrl);
    await once(socket,'open');
    const {send, evaluate, outbound} = connect(socket);
    await send('Page.enable'); await send('Network.enable');
    if (cpuRate > 1) await send('Emulation.setCPUThrottlingRate', {rate: cpuRate});
    await send('Page.addScriptToEvaluateOnNewDocument', {source:
      "window.deep=(s,r=document)=>[...r.querySelectorAll(s),...Array.from(r.querySelectorAll('*')).flatMap(n=>n.shadowRoot?deep(s,n.shadowRoot):[])];"});
    const resize = (width, height) => send('Emulation.setDeviceMetricsOverride',
      {width, height, deviceScaleFactor:1, mobile:width < 768});
    const capture = async (name) => {
      const {data} = await send('Page.captureScreenshot', {format:'png', fromSurface:true});
      const image = Buffer.from(data, 'base64');
      assert(image.length > 4000, 'Unexpected empty screenshot: ' + name);
      fs.writeFileSync(path.join(output, name + '.png'), image);
    };
    await resize(320, 740);
    await send('Page.navigate', {url:origin});
    await waitUntil(() => evaluate("document.readyState==='complete' && !document.getElementById('bottleflip-splash') && deep('flt-glass-pane').length"), 'Flutter home', 65000);
    const firstFrameMs = Math.round(await evaluate('performance.now()'));
    await evaluate("deep('flt-semantics-placeholder')[0]?.click()");
    await waitUntil(async () => (await send('Accessibility.getFullAXTree')).nodes.some(
      n => (n.name?.value || '').includes('計測と録画')), 'Measurement tile', 35000);
    for (const width of widths) {
      const height = width === 768 ? 390 : width <= 430 ? 820 : 900;
      await resize(width, height); await pause(370);
      assert.equal(await evaluate('window.innerWidth'), width);
      assert(await evaluate('document.documentElement.scrollWidth <= window.innerWidth'), 'Horizontal overflow at '+width);
      await capture('home-' + width);
    }
    await resize(390, 820);
    for (const [index, name] of ['home','history','stats','badges','settings'].entries()) {
      const x = 390 * (index + .5) / 5;
      await send('Input.dispatchTouchEvent', {type:'touchStart',touchPoints:[{x,y:785}]});
      await send('Input.dispatchTouchEvent', {type:'touchEnd',touchPoints:[]});
      await pause(460); await capture(name + '-390');
    }
    const foreign = outbound.filter(url => /^https?:/.test(url) && !url.startsWith(origin + '/'));
    assert.deepEqual(foreign, []);
    console.log(JSON.stringify({widths, cpuRate, firstFrameMs, screenshots:15, output, requestedAssetCount:assets.size}));
  } finally {
    socket?.close(); proc.kill(); await ended;
    server.closeAllConnections(); server.close();
    if (path.dirname(fs.realpathSync(profile)) === scratch) {
      fs.rmSync(profile,{recursive:true,force:true,maxRetries:5,retryDelay:300});
    }
  }
}
main().catch(error => { console.error(error); process.exitCode=1; });
