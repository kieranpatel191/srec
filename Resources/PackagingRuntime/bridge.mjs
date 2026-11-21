import { spawn } from 'node:child_process';
import { access, copyFile, mkdir, mkdtemp, open, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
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

async function serve(session, owner) {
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
  if (!await exists(join(store.directory, 'projects.json'))) {
    await store.renameProject('project', 'SOPC 教程对照卡');
  }
  server = await startServer(store, 0, {editor:true, privateHandler: async (req,res) => {
    if (!req.url?.startsWith('/srec/')) return false;
    if (!/^127\.0\.0\.1:\d+$/.test(req.headers.host ?? '') || req.headers['sec-fetch-site'] === 'cross-site') {
      res.writeHead(403); res.end(); return true;
    }
    if (req.url === '/srec/studio' && req.method === 'GET') {
      // Set OpenMotion's own per-day dismissal for this private workspace origin.
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      res.setHeader('Cache-Control', 'no-store');
      res.end(`<!doctype html><meta charset="utf-8"><title>SOPC 教程对照卡</title><script>
        const d = new Date();
        const day = [d.getFullYear(), String(d.getMonth()+1).padStart(2,'0'), String(d.getDate()).padStart(2,'0')].join('-');
        try { localStorage.setItem('openmotion.black-friday-banner.dismissed-on', day); } catch {}
        location.replace('/#project/project');
      </script>`);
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

async function edit(source, session) {
  await mkdir(session, {recursive:true,mode:0o700});
  let info = await activeSession(session);
  if (info) return reply({url:info.url});
  const workspace = join(session, 'workspace');
  const project = join(workspace, 'project');
  if (!await exists(project)) await copySource(source, project);
  const log = await open(join(session,'studio.log'), 'a', 0o600);
  let exited = false;
  const child = spawn(process.execPath,['--no-warnings','--experimental-strip-types',here,root,'serve',session,String(process.ppid)],{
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
      await withProcessLock(join(session,'studio-start.lock'), () => edit(absolute(args[0]), session), 90000);
      break;
    }
    case 'serve': await serve(absolute(args[0]),args[1]); break;
    case 'pull': await copySource(join(absolute(args[0]),'workspace','project'),absolute(args[1])); reply({output:args[1]}); break;
    case 'close': {
      const info = await activeSession(absolute(args[0]));
      if (info) await fetch(new URL('/srec/close',info.url),{method:'POST',headers:{'x-srec-session':info.id},signal:AbortSignal.timeout(2500)});
      reply({closed:true}); break;
    }
    default: throw new Error('未知的包装操作');
  }
} catch (error) { console.error(error?.message ?? String(error)); process.exitCode=1; }
