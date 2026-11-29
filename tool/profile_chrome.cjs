// Measures an isolated Windows Chrome process tree in the actual release UI.
const {spawn, execFileSync} = require('node:child_process');
const {once} = require('node:events');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const {pause, connect, waitUntil, clickLabel} = require('../test/support/chrome_cdp.cjs');
const {latestSession} = require('../test/support/browser_snapshot.cjs');
const project = path.resolve(__dirname, '..');
const build = path.resolve(project, process.argv[2] || 'build/web');
if (!build.startsWith(path.join(project, 'build') + path.sep)) throw Error('Use project build output');
const scratchBase = path.join(project, '.dart_tool');
const hold = Number(process.env.BOTTLEFLIP_PROFILE_SECONDS || 4);
const backupPath = process.env.BOTTLEFLIP_PROFILE_BACKUP;
const backupFile = backupPath ? fs.realpathSync(path.resolve(project, backupPath)) : null;
if (backupFile && (!backupFile.startsWith(fs.realpathSync(scratchBase) + path.sep) ||
    fs.statSync(backupFile).size > 48 * 1024 * 1024)) {
  throw Error('Choose a synthetic backup of at most 48 MiB inside .dart_tool');
}
const soak = process.env.BOTTLEFLIP_SOAK || '';
if (soak && !['home-ai','preview-recording'].includes(soak)) throw Error('Unknown endurance mode');
const soakStates = soak === 'home-ai' ? ['home','AI'] : soak === 'preview-recording' ? ['preview','AI+recording'] : [];
const startTime = Date.now();
const names = {'.js':'text/javascript','.mjs':'text/javascript','.wasm':'application/wasm','.json':'application/json','.html':'text/html','.svg':'image/svg+xml','.png':'image/png','.otf':'font/otf'};
async function socket(url) {
  const s = new WebSocket(url);
  await once(s, 'open');
  return {s, ...connect(s)};
}
async function run() {
  const folder = fs.mkdtempSync(path.join(scratchBase, 'profile-'));
  let totalBytes = 0;
  const server = http.createServer((req, res) => {
    const url = new URL(req.url,'http://localhost').pathname;
    const src = path.resolve(build, '.' + (url === '/' ? '/index.html' : url));
    if (!src.startsWith(build+path.sep) || !fs.existsSync(src) || !fs.statSync(src).isFile()) return res.writeHead(404).end();
    totalBytes += fs.statSync(src).size;
    res.setHeader('Content-Type', names[path.extname(src)] || 'application/octet-stream');
    fs.createReadStream(src).on('error', () => res.destroy()).pipe(res);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const origin = 'http://127.0.0.1:' + server.address().port;
  const chrome = spawn(process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe', [
    '--headless', '--disable-extensions', '--no-first-run', '--disable-background-networking',
    '--disable-component-update','--disable-sync','--no-proxy-server','--remote-debugging-port=0',
    '--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream','--window-size=1150,1024',
    ...(process.env.BOTTLEFLIP_SOFTWARE_RENDERER === '1' ? ['--disable-gpu'] : []),
    '--user-data-dir='+folder,'about:blank'], {windowsHide:true,stdio:'ignore',env:{...process.env,TEMP:folder,TMP:folder,TMPDIR:folder}});
  const end = once(chrome, 'close');
  let browser,page;
  try {
    const port = await waitUntil(() => fs.readFileSync(path.join(folder,'DevToolsActivePort'),'utf8').split(/\r?\n/)[0], 'Chrome port');
    const api = 'http://127.0.0.1:'+port;
    const version = await (await fetch(api+'/json/version')).json();
    browser = await socket(version.webSocketDebuggerUrl);
    const tabs = await (await fetch(api+'/json/list')).json();
    page = await socket(tabs.find(x => x.type==='page').webSocketDebuggerUrl);
    const {send, evaluate} = page;
    const problems = [];
    page.s.addEventListener('message', event => {
      const item = JSON.parse(event.data);
      if (problems.length >= 12) return;
      if (item.method === 'Runtime.exceptionThrown') {
        const error = item.params.exceptionDetails;
        problems.push(error.exception?.description || error.text);
      }
      if (item.method === 'Network.loadingFailed' && !item.params.canceled) {
        problems.push(item.params.errorText);
      }
    });
    await send('Page.enable');
    await send('Network.enable');
    await send('Runtime.enable');
    await send('Page.addScriptToEvaluateOnNewDocument',{source:`
      window.deep=(s,r=document)=>[...r.querySelectorAll(s),...Array.from(r.querySelectorAll('*')).flatMap(n=>n.shadowRoot?deep(s,n.shadowRoot):[])];
      window.addEventListener('flutter-first-frame',()=>window.firstFrame=performance.now());
      if (${Boolean(backupFile)}) {
        const click = HTMLInputElement.prototype.click;
        HTMLInputElement.prototype.click = function () {
          if (this.type === 'file') this.setAttribute('data-profile-file', '');
          else click.call(this);
        };
      }
      window.streamStats=[];window.recorders=[];
      const gum=navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia=async c=>{const s=await gum(c);streamStats.push(new WeakRef(s));return s};
      window.MediaRecorder=class extends MediaRecorder { constructor(...args){super(...args);recorders.push(new WeakRef(this))} };
    `});
    await send('Page.navigate',{url:origin});
    try {
      await waitUntil(()=>evaluate('window.firstFrame'), 'Flutter first frame', 60000);
    } catch (error) {
      const state = await evaluate(`({
        document: document.readyState,
        splash: document.getElementById('startup-status')?.textContent,
        boot: typeof window.bottleFlipCheckUpdate,
        view: Boolean(document.querySelector('flutter-view')),
      })`).catch(() => ({}));
      throw Error('Flutter failed to render: ' + JSON.stringify({state, problems}), {cause: error});
    }
    const homeBytes = totalBytes;
    console.log(JSON.stringify({build:path.basename(build),browser:version.Browser,firstFrameMs:Math.round(await evaluate('firstFrame')),serverBytesAtFirstFrame:homeBytes}));
    await evaluate("deep('flt-semantics-placeholder')[0]?.click()");
    await waitUntil(()=>evaluate("deep('flt-semantics').length"),'semantics');
    async function sample(state, interval = 1200) {
      const start = await browser.send('SystemInfo.getProcessInfo');
      const t = Date.now(); await pause(interval);
      const {processInfo} = await browser.send('SystemInfo.getProcessInfo');
      const dt=(Date.now()-t)/1000;
      const ids=processInfo.map(p=>Number(p.id)).filter(x=>Number.isSafeInteger(x)&&x>0);
      const rows=JSON.parse(execFileSync('powershell.exe',['-NoProfile','-Command',
        '$rows=@(Get-Process -Id '+ids.join(',')+' -ErrorAction SilentlyContinue); if(!$rows.Count){throw "Chrome processes ended"}; ConvertTo-Json -InputObject @($rows | Select-Object Id,WorkingSet64,PrivateMemorySize64) -Compress; exit 0'],{encoding:'utf8',windowsHide:true}));
      const mib=x=>Math.round(x/1048576);
      const types={}; let cpu=0;
      for(const p of processInfo) {
        const os=[].concat(rows).find(r=>r.Id===p.id);
        if(!os)continue;
        const old=start.processInfo.find(q=>q.id===p.id);
        const pct=old?100*(p.cpuTime-old.cpuTime)/dt:0;
        const v=types[p.type]??={working:0,privateCommit:0,cpu:0};
        v.working+=os.WorkingSet64; v.privateCommit+=os.PrivateMemorySize64; v.cpu+=pct;cpu+=pct;
      }
      const heap=await send('Runtime.getHeapUsage');
      console.log(JSON.stringify({state,elapsedSeconds:Math.round((Date.now()-startTime)/1000),rendererWorkingMiB:mib(types.renderer?.working||0),treeWorkingMiB:mib(Object.values(types).reduce((a,v)=>a+v.working,0)),rendererCommitMiB:mib(types.renderer?.privateCommit||0),jsHeapMiB:mib(heap.usedSize),gpuProcessWorkingMiB:mib(types.GPU?.working||0),cpuOneCorePercent:Math.round(cpu),serverBytes:totalBytes,types:Object.fromEntries(Object.entries(types).map(([k,v])=>[k,mib(v.working)]))}));
    }
    async function dwell(state) {
      const duration = soakStates.includes(state) ? 1800 : hold;
      const finish=Date.now()+duration*1000;
      let segmentStart = Date.now();
      do { await pause(Math.min(4000,Math.max(0,finish-Date.now()))); await sample(state);
        if(state === 'AI' || state === 'AI+recording') {
          const session = await readActiveSession();
          if (!session || session.reason || session.changes.at(-1)?.mode !== 'camera') throw Error('Camera session interrupted');
        }
        if (state === 'preview' || state === 'AI' || state === 'AI+recording') {
          if (!await evaluate("streamStats.some(x=>x.deref()?.getVideoTracks().some(t=>t.readyState==='live'))")) throw Error('Lost live track');
        }
        if (state === 'AI+recording' && soak) {
          const active = await evaluate("recorders.some(x=>x.deref()?.state==='recording')");
          if (!active) throw Error('Recording ended before segment boundary');
          if (Date.now()-segmentStart > 160000 && Date.now()+15000 < finish) {
            await click('録画を停止して保存');
            await waitUntil(()=>evaluate("!recorders.some(x=>x.deref()?.state==='recording')"),'segment end');
            await pause(800);
            await click('録画を開始');
            await waitUntil(()=>evaluate("recorders.some(x=>x.deref()?.state==='recording')"),'next segment');
            segmentStart = Date.now();
          }
        }
        if(Date.now()+40000<finish) await pause(30000);
      } while(Date.now()<finish);
    }
    async function click(name) {
      for(const delta of [0,650,650,700,900,-850,-1000,-1200,-1200]) {
        if(delta){await send('Input.dispatchMouseEvent',{type:'mouseWheel',x:500,y:680,deltaX:0,deltaY:delta});await pause(350);}
        const tree=await send('Accessibility.getFullAXTree');
        if(tree.nodes.some(n=>!n.ignored && n.backendDOMNodeId && String(n.name?.value||'').includes(name))){
          await clickLabel(page,name);return;
        }
      }
      throw Error('Missing button '+name);
    }
    if (backupFile) {
      await waitUntil(() => evaluate("Boolean(navigator.serviceWorker.controller)"), 'Offline shell');
      await click('設定');
      async function pickBackup() {
        await click('JSONバックアップから復元');
        const {root} = await send('DOM.getDocument');
        const selector = {nodeId: root.nodeId, selector: 'input[data-profile-file]'};
        const {nodeId} = await send('DOM.querySelector', selector);
        if (!nodeId) throw Error('Backup input did not open');
        await send('DOM.setFileInputFiles', {nodeId, files: [backupFile]});
        await waitUntil(async () => (await send('Accessibility.getFullAXTree')).nodes.some(
          node => !node.ignored && node.name?.value === 'サイズの大きいバックアップ'), 'Large archive confirmation');
        const controls = (await send('Accessibility.getFullAXTree')).nodes;
        const hasRead = controls.some(node => !node.ignored && node.name?.value === '読み込む');
        await clickLabel(page, hasRead ? '読み込む' : '削除');
        await waitUntil(async () => (await send('Accessibility.getFullAXTree')).nodes.some(
          node => !node.ignored && node.name?.value === 'バックアップを復元'), 'Parsed archive', 120000);
      }
      await pickBackup();
      await clickLabel(page, '復元', {exact: true});
      const saves = () => evaluate("deep('flt-semantics').some(node => node.textContent.includes('バックアップを復元しました') || node.getAttribute('aria-label')?.includes('バックアップを復元しました'))");
      await waitUntil(saves, 'First backup committed', 120000);
      await pause(3500);
      await sample('prior backup');
      let finished = false;
      const restoring = (async () => {
        await pickBackup();
        await clickLabel(page, '復元', {exact: true});
        await waitUntil(saves, 'Second backup committed', 120000);
      })().finally(() => { finished = true; });
      // Observe both the import and its atomic write over an existing archive.
      do {
        await sample('restore', 300);
      } while (!finished);
      await restoring;
      return;
    }
    await dwell('home');
    await click('計測と録画');
    await click('カメラを開く');
    await waitUntil(()=>evaluate("streamStats.some(x=>x.deref()?.getVideoTracks().some(t=>t.readyState==='live'))"),'live video');
    await dwell('preview');
    const before=Date.now();
    await click('計測を開始');
    async function readActiveSession() {
      return evaluate(latestSession);
    }
    await waitUntil(async()=> (await readActiveSession())?.changes[0].mode==='camera','camera session');
    console.log(JSON.stringify({startClickToPersistMs:Date.now()-before,settings:await evaluate("streamStats[0].deref()?.getVideoTracks()[0].getSettings().frameRate")}));
    await dwell('AI');
    await click('録画を開始');
    await waitUntil(()=>evaluate("recorders.some(x=>x.deref()?.state==='recording')"),'recording');
    await dwell('AI+recording');
    await click('録画を停止して保存');
    await waitUntil(()=>evaluate("!recorders.some(x=>x.deref()?.state==='recording')"),'recording stop');
    await pause(800); await click('計測を終了');
    await waitUntil(async()=> (await readActiveSession())?.reason==='stopped','session end');
    await click('カメラを閉じる');
    await waitUntil(()=>evaluate("!streamStats.some(x=>x.deref()?.getTracks().some(t=>t.readyState==='live'))"),'tracks released');
    await dwell('stopped');
    if (process.env.BOTTLEFLIP_PROFILE_RETURN_HOME === '1') {
      await click('戻る');
      await waitUntil(async () => {
        const tree = await send('Accessibility.getFullAXTree');
        return tree.nodes.some(node => !node.ignored &&
          String(node.name?.value || '').includes('計測と録画'));
      }, 'Return to home after capture');
      await pause(30000);
      await sample('returned-home-30s');
      await pause(90000);
      await sample('returned-home-120s');
    }
    const external=page.outbound.filter(u=>/^https?:/.test(u)&&!u.startsWith(origin+'/'));
    console.log(JSON.stringify({externalPageRequests:external.length}));
  } finally {
    try { await browser?.send('Browser.close'); } catch {}
    const fallback=setTimeout(()=>chrome.kill(),4000);
    if(!browser)chrome.kill();
    await end;clearTimeout(fallback);page?.s.close();browser?.s.close();
    server.closeAllConnections();server.close();
    if(path.dirname(fs.realpathSync(folder))===fs.realpathSync(scratchBase))fs.rmSync(folder,{recursive:true,force:true,maxRetries:5,retryDelay:300});
  }
}
run().catch(e=>{console.error(e);process.exitCode=1});
