import { spawn } from 'node:child_process';
import { access, copyFile, mkdir, mkdtemp, open, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
import { join, dirname, resolve, extname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { setTimeout as pause } from 'node:timers/promises';

const [root, action, ...args] = process.argv.slice(2);
const app = join(root, 'openmotion');
const here = fileURLToPath(import.meta.url);
const projectModule = name => import(pathToFileURL(join(app, name)).href);
const metadata = 'srec-session.json';
const reply = result => console.log(JSON.stringify(result));
const absolute = arg => {
  if (!arg || resolve(arg) !== arg) throw new Error('需要绝对文件路径');
  return arg;
};
async function exists(path) {
  try { await access(path); return true; }
  catch (e) { if (e.code === 'ENOENT') return false; throw e; }
}

// Preserve the native source files OpenMotion actually persists (including
// its two hidden Studio edit manifests). Exclude exports, caches and secrets.
async function copySource(source, destination) {
  const { WorkspaceStore } = await projectModule('workspace.ts');
  const catalog = new WorkspaceStore(dirname(source));
  const files = await catalog.files(source, true);
  if (!files.some(f => f.path === 'index.html')) throw new Error('包装工程缺少 index.html');
  if (await exists(destination)) throw new Error('回传目录已存在；请使用新的版本目录');
  await mkdir(dirname(destination), {recursive:true});
  const temp = await mkdtemp(join(dirname(destination), '.srec-copy-'));
  try {
    for (const file of files) {
      await mkdir(dirname(join(temp, file.path)), {recursive:true});
      await copyFile(await catalog.safePath(file.path, source, true), join(temp, file.path));
    }
    const revision = catalog.revision(files);
    if (catalog.revision(await catalog.files(temp,true)) !== revision ||
        catalog.revision(await catalog.files(source,true)) !== revision) {
      throw new Error('OpenMotion 正在保存改动，请稍后再同步。');
    }
    await rename(temp, destination);
  } finally { await rm(temp, {recursive:true, force:true}); }
}

async function activeSession(session) {
  let info;
  try { info = JSON.parse(await readFile(join(session, metadata), 'utf8')); }
  catch (e) { if (e.code === 'ENOENT') return null; throw e; }
  const url = new URL(info.url);
  if (url.hostname !== '127.0.0.1' || url.protocol !== 'http:') throw new Error('编辑会话地址无效');
  try {
    const res = await fetch(new URL('/srec/identity', url), {signal:AbortSignal.timeout(1500)});
    if ((await res.json()).id === info.id) return info;
  } catch {}
  return null;
}

// Opening a legacy composition stamps each HTML element with an internal
// identifier. Those generated attributes do not represent an editor change.
async function cardRevision(store, directory) {
  const files = await store.files(directory, true);
  for (const file of files.filter(file => extname(file.path) === '.html')) {
    const html = await readFile(await store.safePath(file.path, directory, true), 'utf8');
    const content = html.replace(/(<[a-z][\w:-]*) data-hf-id="hf-[a-z0-9]+"/gi, '$1');
    file.size = Buffer.byteLength(content);
    file.hash = createHash('sha256').update(content).digest('hex');
  }
  return store.revision(files);
}

// The Studio iframe opts into OpenMotion's host-owned navigation. The native
// host awaits the upstream save event and indicator before it can read a draft.
function cardEditorPage(id) {
  return `<!doctype html><html lang="zh-CN"><meta charset="utf-8"><title>编辑动效</title>
  <style>html,body,iframe{background:#1b1b1b;width:100%;height:100%;margin:0;border:0;display:block}</style>
  <iframe id="studio" title="片段动效" sandbox="allow-scripts allow-same-origin" src="/?embed=1&amp;hostChrome=1&amp;sidebar=0&amp;project=project#project/project"></iframe>
  <script>
    const frame=document.getElementById('studio');
    const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
    const native=window.webkit?.messageHandlers?.srecCard;
    let ready=false;
    async function command(path,method='GET') {
      const response=await fetch(path,{method,cache:'no-store',headers:{'X-SREC-Session':${JSON.stringify(id)}}});
      const data=await response.json();
      if(!response.ok)throw new Error(data.error||'读取动效工程失败。');
      return data;
    }
    async function flush() {
      if(!ready)throw new Error('动效编辑器仍在载入。');
      const view=frame.contentWindow, doc=frame.contentDocument;
      doc.activeElement?.blur();
      await delay(0);
      const detail={promises:[]};
      view.dispatchEvent(new view.CustomEvent('hf-studio-flush-pending-edits',{detail}));
      let timeout;
      try {
        await Promise.race([Promise.all(detail.promises),new Promise((_,reject)=>{
          timeout=setTimeout(()=>reject(new Error('编辑器仍在保存，请稍后重试。')),12000);
        })]);
      }finally{clearTimeout(timeout);}
      // The status also tracks non-debounced writes, undo and failed saves.
      let clean=0;
      const deadline=Date.now()+12000;
      while(Date.now()<deadline) {
        const state=doc.querySelector('.motion-autosave-status')?.dataset.state;
        if(state==='error')throw new Error('动效草稿尚未保存，请在编辑器中处理后重试。');
        clean=state==='saved'?clean+1:0;
        if(clean===3)return;
        await delay(100);
      }
      throw new Error('编辑器仍在保存，请稍后重试。');
    }
    window.srecCard={
      unlock(){frame.inert=false;},
      async finish(){
        frame.inert=true;
        try {await flush(); return (await command('/srec/seal','POST')).changed;}
        catch(e){ frame.inert=false; throw e; }
      },
      async fade(enabled) {
        frame.inert=true;
        try { await flush(); await command('/srec/entry-fade/'+(enabled?'on':'off'),'POST'); }
        catch(e){frame.inert=false;throw e;}
        frame.inert=false;
        const stage=frame.contentDocument.querySelector('[data-testid="preview-zoom-stage"]');
        if(enabled && stage)stage.animate([{opacity:0},{opacity:1}],{duration:550,easing:'cubic-bezier(.333,.667,.667,1)'});
        return true;
      }
    };
    frame.addEventListener('load',async()=>{
      ready=false;
      try {
        const doc=frame.contentDocument;
        const style=doc.createElement('style');
        style.textContent='.motion-header-project,.motion-header-trailing,.motion-project-navigation-trigger,.om-app-header,.om-app-rail,.om-project-navigation{display:none!important}';
        doc.head.append(style);
        const deadline=Date.now()+45000;
        while(Date.now()<deadline) {
          if(doc.querySelector('.motion-autosave-status') && doc.querySelector('[data-editor-initializing="false"] [data-studio-timeline]')) {
            const status=await command('/srec/card-state');
            frame.contentWindow.srecDidPresentTimeline?.();
            ready=true; frame.inert=false; native?.postMessage({ready:true,fade:status.fade}); return;
          }
          await delay(150);
        }
        throw new Error('无法载入片段时间线，请重试。');
      }catch(error){ native?.postMessage({error:String(error.message||error)}); }
    });
  </script></html>`;
}

const fadeTag = /<script id="srec-card-entry-fade">[\s\S]*?<\/script>/;
const fadeScript = `<script id="srec-card-entry-fade">
(() => {
  const root = document.querySelector('[data-composition-id]');
  const timeline = root && window.__timelines?.[root.dataset.compositionId];
  if (timeline) timeline.fromTo(root.querySelector('#card') || root, {opacity:0},
    {opacity:1,duration:0.55,ease:'power1.out'},0);
})();
</script>`;

async function setCardFade(store, enabled) {
  const current=await store.get();
  const html=current.project?.html;
  if (!html || !/<\/body>/i.test(html)) throw new Error('找不到可编辑的片段画面。');
  const clean=html.replace(fadeTag,'');
  const result=enabled?clean.replace(/<\/body>/i,fadeScript+'</body>'):clean;
  if (result!==html) await store.writeFiles(current.revision,[{path:'index.html',content:result}]);
}

async function serve(session, owner, sourceRevision, name) {
  process.env.MOTION_DATA_DIR = join(session, 'workspace');
  const { WorkspaceStore } = await projectModule('workspace.ts');
  const { startServer } = await projectModule('server.ts');
  const id = randomUUID();
  let server;
  let stopping = false;
  async function stop() {
    if (stopping) return;
    stopping = true;
    try { await server?.close(); } finally { process.exit(0); }
  }
  const store = new WorkspaceStore(process.env.MOTION_DATA_DIR);
  const entryPreference = join(session,'srec-card-entry.json');
  const preferredFade = async () => (await exists(entryPreference)) ? JSON.parse(await readFile(entryPreference,'utf8')) : null;
  if (!await exists(join(store.directory, 'projects.json'))) {
    await store.renameProject('project', name || 'SOPC 教程对照卡');
  }
  server = await startServer(store, 0, {editor:true, privateHandler: async (req,res) => {
    if (!req.url?.startsWith('/srec/')) return false;
    if (!/^127\.0\.0\.1:\d+$/.test(req.headers.host ?? '') || req.headers['sec-fetch-site'] === 'cross-site') {
      res.writeHead(403); res.end(); return true;
    }
    if (req.url === '/srec/studio' && req.method === 'GET') {
      res.setHeader('Content-Type','text/html; charset=utf-8');
      res.setHeader('Cache-Control','no-store');
      res.setHeader('Content-Security-Policy',"default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; frame-src 'self'; object-src 'none'");
      res.end(cardEditorPage(id));
      return true;
    }
    if ((req.url === '/srec/card-state' && req.method === 'GET') || (req.url === '/srec/seal' && req.method === 'POST') ||
        (/^\/srec\/entry-fade\/(on|off)$/.test(req.url) && req.method === 'POST')) {
      if (req.headers['x-srec-session'] !== id) {res.writeHead(403); res.end(); return true;}
      res.setHeader('Cache-Control','no-store');
      res.setHeader('Content-Type','application/json');
      if (req.url.startsWith('/srec/entry-fade/')) {
        const temp=join(session,'.'+randomUUID());
        await writeFile(temp,JSON.stringify(req.url.endsWith('/on')),{mode:0o600});
        await rename(temp,entryPreference);
      }
      const fade=await preferredFade();
      // Merge the native choice after all upstream timeline edits have flushed.
      if (req.url === '/srec/seal' && fade!==null) await setCardFade(store,fade);
      const revision=await cardRevision(store,store.projectDirectory);
      const html=await store.readFile('index.html');
      res.end(JSON.stringify({changed:revision!==sourceRevision,fade:fade??fadeTag.test(html.content)}));
      return true;
    }
    if (req.url === '/srec/identity' && req.method === 'GET') {
      res.setHeader('Content-Type','application/json'); res.end(JSON.stringify({id})); return true;
    }
    if (req.url === '/srec/close' && req.method === 'POST' && req.headers['x-srec-session'] === id) {
      res.end('ok'); setImmediate(stop); return true;
    }
    return false;
  }});
  const info = await server.info();
  const temp = join(session, '.' + randomUUID());
  await writeFile(temp, JSON.stringify({id,url:new URL('/srec/studio',info.studioUrl).href}), {mode:0o600});
  await rename(temp, join(session,metadata));
  process.on('SIGTERM', stop); process.on('SIGINT', stop);
  if (Number(owner)>1) setInterval(() => {
    try { process.kill(Number(owner), 0); } catch { void stop(); }
  },3000).unref();
}

async function edit(source, session, name) {
  await mkdir(session, {recursive:true,mode:0o700});
  let info = await activeSession(session);
  if (info) return reply({url:info.url});
  const workspace = join(session, 'workspace');
  const project = join(workspace, 'project');
  if (!await exists(project)) await copySource(source, project);
  const { WorkspaceStore } = await projectModule('workspace.ts');
  const catalog = new WorkspaceStore(dirname(source));
  const sourceRevision = await cardRevision(catalog,source);
  const log = await open(join(session,'studio.log'), 'a', 0o600);
  let exited = false;
  const child = spawn(process.execPath,['--no-warnings','--experimental-strip-types',here,root,'serve',session,String(process.ppid),sourceRevision,name || 'SOPC 教程对照卡'],{
    cwd:app, detached:true, stdio:['ignore',log.fd,log.fd],env:{...process.env,MOTION_DATA_DIR:workspace}
  });
  child.once('exit',()=>{exited=true;}); child.once('error',()=>{exited=true;});
  child.unref(); await log.close();
  const until = Date.now()+85000;
  while (Date.now()<until && !exited) {
    await pause(180); info = await activeSession(session);
    if (info) return reply({url:info.url});
  }
  child.kill('SIGTERM');
  throw new Error('OpenMotion 未能打开。'+(await readFile(join(session,'studio.log'),'utf8')).slice(-1200));
}

async function render(project, output, fps) {
  await access(join(project,'index.html'));
  const format = extname(output).slice(1).toLowerCase();
  if (!['mp4','mov'].includes(format) || !Number.isInteger(fps) || fps < 1 || fps > 120) throw new Error('包装格式或帧率无效');
  await mkdir(dirname(output), {recursive:true});
  const temp = join(dirname(output), '.srec-'+randomUUID()+'.'+format);
  const { runHyperframes } = await projectModule('hyperframes.ts');
  try {
    const result = await runHyperframes(app, project, ['render',project,'--format',format,'--fps',String(fps),'--output',temp,'--workers','1','--no-best-effort','--quiet'], 600000);
    if (result.code || !await exists(temp)) throw new Error((result.stderr || result.stdout || '动效渲染失败').slice(-1400));
    await rename(temp,output);
    reply({output});
  } finally { await rm(temp,{force:true}); }
}

try {
  switch(action) {
    case 'render': await render(absolute(args[0]),absolute(args[1]),Number(args[2]??30)); break;
    case 'edit': {
      const session = absolute(args[1]);
      const { withProcessLock } = await projectModule('shared/process-lock.ts');
      await withProcessLock(join(session,'studio-start.lock'), () => edit(absolute(args[0]), session, args[2]), 90000);
      break;
    }
    case 'serve': await serve(absolute(args[0]),args[1],args[2],args[3]); break;
    case 'pull': await copySource(join(absolute(args[0]),'workspace','project'),absolute(args[1])); reply({output:args[1]}); break;
    case 'close': {
      const info = await activeSession(absolute(args[0]));
      if (info) await fetch(new URL('/srec/close',info.url),{method:'POST',headers:{'x-srec-session':info.id},signal:AbortSignal.timeout(2500)});
      reply({closed:true}); break;
    }
    default: throw new Error('未知的包装操作');
  }
} catch (error) { console.error(error?.message ?? String(error)); process.exitCode=1; }
