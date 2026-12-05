import http from 'node:http';
import {readFile, stat, mkdir, writeFile} from 'node:fs/promises';
import {existsSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawn} from 'node:child_process';
import {F13Client} from './frame_protocol.mjs';
import {frameApi} from './frame_api.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const rootArgument = process.argv.slice(2).find(arg => !arg.startsWith('--'));
const root = path.resolve(rootArgument ?? (existsSync(path.join(here, 'index.html')) ? here : path.join(here, '..', 'build', 'web')));
const port = Number(process.env.BIGME_PORT ?? 8787);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('BIGME_PORT must be a port number from 1 to 65535.');
const localUrl = `http://127.0.0.1:${port}/`;
const autoOpen = process.argv.includes('--open-browser');
function openBrowser() {
  const command = process.platform === 'win32' ? 'rundll32.exe' : process.platform === 'darwin' ? 'open' : 'xdg-open';
  const args = process.platform === 'win32' ? ['url.dll,FileProtocolHandler', localUrl] : [localUrl];
  const browser = spawn(command, args, {detached:true, stdio:'ignore', windowsHide:true});
  browser.on('error', () => console.log(`Open ${localUrl} in your browser.`));
  browser.unref();
}
const runtimeDirectory=path.join(here,'..','.runtime');
const copyCatalog=path.join(runtimeDirectory,'frame-saved-copies.json');
let savedCopies=[];
try {savedCopies=JSON.parse(await readFile(copyCatalog,'utf8'));}catch { /* No local copy catalog yet. */ }
const api = frameApi(new F13Client({onUploadTrace:async trace=>{
  await mkdir(runtimeDirectory,{recursive:true});
  await writeFile(path.join(runtimeDirectory,'last-frame-upload.json'),JSON.stringify(trace,null,2));
},savedCopies,onCopiesChanged:async copies=>{
  await mkdir(runtimeDirectory,{recursive:true});
  await writeFile(copyCatalog,JSON.stringify(copies,null,2));
}}), {port});
if (!existsSync(path.join(root, 'index.html'))) throw new Error('Web build missing. Follow WEB_TESTING.md to build it first.');
const types = {'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.mjs':'text/javascript; charset=utf-8','.json':'application/json','.wasm':'application/wasm','.png':'image/png','.ttf':'font/ttf','.otf':'font/otf','.ico':'image/x-icon','.svg':'image/svg+xml'};
const server = http.createServer(async (req, res) => {
  try {
    if (await api(req, res)) return;
    if (!['GET','HEAD'].includes(req.method)) {res.writeHead(405);res.end();return;}
    const url = new URL(req.url, 'http://localhost');
    const requested = decodeURIComponent(url.pathname);
    const filename = path.resolve(root, '.' + requested);
    if (filename !== root && !filename.startsWith(root + path.sep)) {res.writeHead(403);res.end();return;}
    const entry = await stat(filename);
    const target = entry.isDirectory() ? path.join(filename, 'index.html') : filename;
    const bytes = await readFile(target);
    res.writeHead(200, {'Content-Type':types[path.extname(target)] ?? 'application/octet-stream','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
    res.end(req.method === 'HEAD' ? undefined : bytes);
  } catch {res.writeHead(404);res.end('Not found');}
});
server.on('error', async error => {
  if (error.code === 'EADDRINUSE' && autoOpen) {
    try {
      const response = await fetch(new URL('api/frame/status', localUrl), {signal:AbortSignal.timeout(2000)});
      const status = await response.json();
      if (response.ok && typeof status.token === 'string' && typeof status.cipherReady === 'boolean') {
        console.log('Bigme Studio is already running. Opening the existing app.');
        openBrowser();
        return;
      }
    } catch { /* Report the occupied port without stopping another service. */ }
  }
  console.error(error.code === 'EADDRINUSE'
    ? `Port ${port} is already in use. Close the other server window and try again.`
    : `Could not start Bigme Studio: ${error.message}`);
  process.exitCode = 1;
});
server.listen(port, '127.0.0.1', () => {
  console.log(`Bigme Studio: ${localUrl}\nKeep this window open. Ctrl+C stops the local server.\nFrame bridge ready. No frame commands are sent until requested.`);
  if (autoOpen) openBrowser();
});
