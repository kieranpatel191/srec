// Render the team's browser bundle. Node only loads the app's pinned renderer.
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const {selectComposition, renderMedia} = require('@remotion/renderer');

async function main() {
  const [folder, id, parameters, output] = process.argv.slice(2);
  const root = fs.realpathSync(folder);
  const inputProps = JSON.parse(fs.readFileSync(parameters, 'utf8'));
  const types = {'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json','.wasm':'application/wasm','.mp4':'video/mp4','.webm':'video/webm','.svg':'image/svg+xml','.jpg':'image/jpeg','.png':'image/png','.woff2':'font/woff2'};
  const server = http.createServer((req, res) => {
    try {
      const request = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
      const file = fs.realpathSync(path.join(root, request === '/' ? 'index.html' : request));
      if (!file.startsWith(root + path.sep) || !fs.statSync(file).isFile()) throw Error();
      const size = fs.statSync(file).size;
      res.setHeader('Content-Type', types[path.extname(file)] || 'application/octet-stream');
      res.setHeader('Content-Security-Policy', "default-src 'self' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; style-src 'self' 'unsafe-inline'; connect-src 'self' data: blob:; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'");
      res.setHeader('Accept-Ranges', 'bytes');
      const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
      let start = 0, end = size - 1;
      if (range) {
        start = Number(range[1]); end = range[2] ? Math.min(Number(range[2]), end) : end;
        if (start > end) { res.writeHead(416); return res.end(); }
        res.setHeader('Content-Range', `bytes ${start}-${end}/${size}`);
        res.statusCode = 206;
      }
      res.setHeader('Content-Length', end - start + 1);
      if (req.method === 'HEAD' || size === 0) return res.end();
      const stream = fs.createReadStream(file, {start, end});
      stream.on('error', () => res.destroy()); res.on('close', () => stream.destroy()); stream.pipe(res);
    } catch { res.writeHead(404); res.end(); }
  });
  await new Promise((resolve,reject) => { server.once('error',reject); server.listen(0,'127.0.0.1',resolve); });
  try {
    const options = {serveUrl: `http://127.0.0.1:${server.address().port}`, inputProps,
                     browserExecutable: process.env.HYPERFRAMES_BROWSER_PATH, logLevel:'error', timeoutInMilliseconds:20000};
    const composition = await selectComposition({...options, id});
    if (composition.durationInFrames / composition.fps > 120 || composition.width * composition.height > 4096 * 2304) {
      throw Error('模板超出片段范围（最长 120 秒，最高 4K）');
    }
    await renderMedia({...options, composition, codec:'h264', muted:true, concurrency:2, outputLocation:output,
                       licenseKey:process.env.REMOTION_LICENSE_KEY});
  } finally { server.closeAllConnections(); server.close(); }
}
main().catch(error => {console.error(error.message); process.exitCode=1;});
