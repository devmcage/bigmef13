import http from 'node:http';
import {createHash, randomBytes} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {createFrameCipher} from './frame_cipher.mjs';

export function privateAddress(host) {
  if (typeof host !== 'string' || !/^(\d{1,3}\.){3}\d{1,3}$/.test(host)) throw Error('Enter a private IPv4 address.');
  const a = host.split('.').map(Number);
  if (a.some((n, i) => n > 255 || String(n) !== host.split('.')[i]) || a[3] === 0 || a[3] === 255 || !(a[0] === 10 || a[0] === 192 && a[1] === 168 || a[0] === 172 && a[1] >= 16 && a[1] <= 31)) throw Error('Only private LAN addresses are supported.');
  return host;
}
export function safePath(path, allowEmpty = false) {
  if (typeof path !== 'string' || path.length > 240 || (!path && !allowEmpty) || /[\x00-\x1f\x7f\\]/.test(path) || path.split('/').some(s => s === '.' || s === '..') || path.includes('//')) throw Error('Invalid frame path.');
  return path;
}
const encodePath = value => encodeURIComponent(value).replaceAll('%2F','/');
export function parseFiles(text) {
  const files = [], dirs = []; let section;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;
    if (line === 'dir:' || line === 'file:') {section = line; continue;}
    const inline = /^(dir|file):(.+)$/.exec(line);
    if (inline) {safePath(inline[2]);(inline[1]==='file'?files:dirs).push(inline[2]);continue;}
    if (!section) throw Error('Unrecognized frame file-list response.');
    safePath(line);
    (section === 'file:' ? files : dirs).push(line);
  }
  if (!section && text.trim() && !files.length && !dirs.length) throw Error('Unrecognized frame file-list response.');
  return {files, dirs};
}
export function parseConfig(text) {
  text=String(text).replace(/^\uFEFF/,'').replace(/\0+$/,'').trim();
  let value;
  try {value = JSON.parse(text);} catch {value = Object.fromEntries(text.split(/\r?\n/).filter(s => !/^\s*[#;]/.test(s) && s.includes('=')).map(s => {const i=s.indexOf('=');return [s.slice(0,i).trim(),s.slice(i+1).trim()];}));}
  if (!value || typeof value!=='object' || Array.isArray(value)) throw Error('Unrecognized slideshow configuration.');
  const fields=Object.fromEntries(Object.entries(value).map(([k,v])=>[k.toLowerCase(),v]));
  const numeric=v=>typeof v==='number'?v:typeof v==='string' && v.trim()!==''?Number(v):NaN;
  const mode=numeric(fields.sdcardmode);
  let interval=numeric(fields.interval), order=typeof fields.order==='string'?fields.order.trim().toLowerCase():fields.order;
  if (!Number.isInteger(mode) || ![0,1].includes(mode)) throw Error('Unrecognized slideshow configuration.');
  // Paused firmware may omit inactive timing/order or return zero/null. Keep
  // those explicitly unknown rather than inventing playback preferences or
  // rejecting the independently verified paused flag.
  if (mode===0) {
    if (fields.interval==null || String(fields.interval).trim()==='' || interval===0) interval=null;
    if (order==null || ['', 'null', '(null)'].includes(order)) order=null;
  }
  if (!(interval===null && mode===0) && (!Number.isInteger(interval) || interval<1) ||
      !(order===null && mode===0) && !['random','sequential'].includes(order)) throw Error('Unrecognized slideshow configuration.');
  return {interval, sdcardMode: mode, order};
}
export function requestFrame(host, method, path, headers = {}, body = Buffer.alloc(0), {port=80, timeout=30000, deadline=0, maxBytes=40 * 1024 * 1024}={}) {
  return new Promise((resolve, reject) => {
    const req = http.request({host, port, method, path, agent:false, headers:{Connection:'close', ...headers, ...(body.length ? {'Content-Length':body.length} : {})}}, res => {
      const chunks=[]; let size=0;
      res.on('data', b => {size += b.length; if (size > maxBytes) res.destroy(Error('Frame response too large.')); else chunks.push(b);});
      res.on('error', reject);
      res.on('end', () => res.statusCode >= 200 && res.statusCode < 300 ? resolve(Buffer.concat(chunks)) : reject(Error(`Frame returned HTTP ${res.statusCode}. No automatic retry was made.`)));
    });
    req.setTimeout(timeout, () => req.destroy(Error('Frame timed out. For a write, check the frame before retrying.')));
    if (deadline > 0) {
      const timer = setTimeout(() => req.destroy(Error('Device discovery timed out.')), deadline);
      req.once('close', () => clearTimeout(timer));
    }
    req.on('error', reject);
    if (method==='PUT' && path==='/upload' && body.length) {
      // Bigme's C1042v1 RequestBody flushes each 6,144-byte write. Keep HTTP
      // Content-Length framing and stream sequentially; do not use HTTP chunked
      // encoding or queue an entire multi-megabyte payload in one write.
      req.setTimeout(60000);
      req.once('finish',()=>req.setTimeout(timeout));
      const connectTimer=setTimeout(()=>req.destroy(Error('Frame upload connection timed out. No automatic retry was made.')),15000);
      req.once('close',()=>clearTimeout(connectTimer));
      req.once('socket',socket=>{
        socket.setNoDelay(true);
        if (socket.connecting) socket.once('connect',()=>clearTimeout(connectTimer));
        else clearTimeout(connectTimer);
      });
      req.flushHeaders();
      let offset=0;
      const next=()=>{
        if (req.destroyed) return;
        if (offset===body.length) {req.end();return;}
        const chunk=body.subarray(offset,Math.min(offset+6144,body.length));offset+=chunk.length;
        req.write(chunk,error=>error?req.destroy(error):next());
      };
      next();
    } else req.end(body);
  });
}
export class F13Client {
  constructor({cipher = createFrameCipher(), request = requestFrame, onUploadTrace = null, savedCopies = [], onCopiesChanged = null} = {}) {
    this.cipher=cipher;this.request=request;this.onUploadTrace=onUploadTrace;this.device=null;this.host=null;this.known=new Set();this.filesystem=false;
    this.onCopiesChanged=onCopiesChanged;
    this.savedCopies=Array.isArray(savedCopies)?savedCopies.filter(c=>c && /^[a-f0-9]{64}$/.test(c.device) && /^photos\/[^/]+\/bin\/[a-f0-9]{32}_f13$/.test(c.path) && !/[\x00-\x1f\\]/.test(c.path) && !c.path.split('/').some(s=>s==='.'||s==='..') && /^[a-f0-9]{64}$/.test(c.sha256)):[];
  }
  deviceKey() {return createHash('sha256').update(this.device.serial).digest('hex');}
  async rememberCopy(path, bytes) {
    safePath(path);
    if (!/^photos\/[^/]+\/bin\/[a-f0-9]{32}_f13$/.test(path)) return;
    const device=this.deviceKey();
    this.savedCopies=this.savedCopies.filter(c=>c.device!==device || c.path!==path);
    this.savedCopies.push({device,path,sha256:createHash('sha256').update(bytes).digest('hex')});
    // Persistence is a local convenience; it must not turn a verified transfer
    // into an apparent failure that encourages another upload.
    if(this.onCopiesChanged)try {await this.onCopiesChanged(this.savedCopies);}catch { /* The current session retains its verified copy. */ }
  }
  async includeSavedCopies(result, prefix) {
    const device=this.deviceKey();let changed=false;
    for (const copy of [...this.savedCopies]) {
      if(copy.device!==device || copy.path.slice(0,copy.path.lastIndexOf('/'))!==prefix || result.files.includes(copy.path))continue;
      let exists=false;
      try {
        const bytes=await this.request(this.host,'GET','/getFile',{path:encodePath(copy.path)},Buffer.alloc(0),{timeout:10000,maxBytes:1_000_000});
        exists=bytes.length===960000 && createHash('sha256').update(bytes).digest('hex')===copy.sha256;
      }catch(e){if(!/HTTP 40[04]/.test(e.message))throw e;}
      if(exists){result.files.push(copy.path);this.known.add(copy.path);}
      else {this.savedCopies=this.savedCopies.filter(c=>c!==copy);this.known.delete(copy.path);changed=true;}
    }
    if(changed && this.onCopiesChanged)try {await this.onCopiesChanged(this.savedCopies);}catch { /* Retry persistence on a future change. */ }
    return result;
  }
  async info(host, options) {
    const text = (await this.request(host, 'GET', '/getDeviceInfo', {}, Buffer.alloc(0), options)).toString('utf8').trim();
    let json;
    try {json = JSON.parse(text.startsWith('{') ? text : this.decode(text));} catch {throw Error('Device information could not be decoded. The response may use an unsupported frame protocol.');}
    if (typeof json.deviceSn !== 'string' || !json.deviceSn.startsWith('F13') || typeof json.fwVersion !== 'string') throw Error('The responding device is not an identified F13.');
    const battery=Number(json.battery);
    return {serial:json.deviceSn.slice(0,100), firmware:json.fwVersion.slice(0,100), battery:json.battery!=null && Number.isFinite(battery) && battery>=0 && battery<=100?battery:null, sdcard:json.sdcard===true || json.sdcard===1 || json.sdcard==='1', host};
  }
  decode(text) {if (!this.cipher) throw Error('Frame protocol decoder unavailable. Restart the helper.'); return this.cipher.decrypt(text);}
  textResponse(bytes) {
    const text=bytes.toString('utf8').trim();
    if (this.cipher && text.length && text.length%4===0 && /^[A-Za-z0-9+/\r\n]+={0,2}$/.test(text)) {
      try {return this.cipher.decrypt(text);} catch { /* Older firmware can return plaintext. */ }
    }
    return text;
  }
  async connect(host) {
    this.device=null; this.known.clear(); this.host=null;this.filesystem=false;
    privateAddress(host); const info=await this.info(host); this.host=host;this.device=info;return info;
  }
  async identity() {
    if (!this.device) throw Error('Connect to your F13 first.');
    const info=await this.info(this.host);
    if (info.serial!==this.device.serial) {this.device=null;this.known.clear();throw Error('Frame identity changed. Reconnect before sending commands.');}
    return info;
  }
  async list(dir='') {
    await this.identity(); safePath(dir,true);
    if (dir.startsWith('/')) throw Error('Folder names must be relative.');
    if (this.filesystem) return this.listFilesystem(dir);
    let result;
    try {result=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(dir)})).toString());}
    catch(e) {
      // Firmware 2.2.8 exposes the physical photos/<category>/bin layout.
      // A read-only root probe distinguishes it from the newer virtual layout.
      if (!e.message.includes('HTTP 400')) throw e;
      const rootText=(await this.request(this.host,'GET','/getFileList',{dir:'photos'})).toString();
      if (!/^dir:.+/m.test(rootText)) throw e;
      this.filesystem=true;
      return this.listFilesystem(dir,parseFiles(rootText));
    }
    let categoryRoot;
    if (!dir) categoryRoot=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:'photos'})).toString());
    // Missing virtual paths can return HTTP 200 with an empty body on 2.2.8,
    // not just HTTP 400. Positively inspect the category structure before
    // treating an empty response as an empty gallery or choosing an upload dir.
    if (result.files.length===0 && !dir.includes('/')) {
      categoryRoot??=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:'photos'})).toString());
      const category=dir || (categoryRoot.dirs.includes('uncategorized')?'uncategorized':categoryRoot.dirs.find(p=>!['bin','original','thumb'].includes(p.toLowerCase())));
      if (category && categoryRoot.dirs.includes(category)) {
        try {
          const parent=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(`photos/${category}`)})).toString());
          if (parent.dirs.includes('bin')) {this.filesystem=true;return this.listFilesystem(dir,categoryRoot);}
        } catch(e) {if(!/HTTP 40[04]/.test(e.message))throw e;}
      }
    }
    for (const p of this.known) if (p.slice(0,p.lastIndexOf('/'))===dir) this.known.delete(p);
    const files=result.files.filter(name=>name!=='0'.repeat(32)).map(name => {if(name.includes('/'))throw Error('Unexpected filename in listing.');const path=`${dir}/${name}`; safePath(path);this.known.add(path);return path;});
    // The app separately enumerates photos for category folders, while the
    // empty dir identifies uncategorized images for read/delete/playback.
    const dirs=dir ? result.dirs : categoryRoot.dirs.filter(p=>!['uncategorized','bin','original','thumb'].includes(p.toLowerCase()));
    return {files,dirs};
  }
  async listFilesystem(dir='',root=null) {
    root??=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:'photos'})).toString());
    const category=dir || 'uncategorized';
    if (category.includes('/') || !root.dirs.includes(category)) throw Error('Choose a category from the frame folder list.');
    const prefix=`photos/${category}/bin`;
    const result=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(prefix)})).toString());
    for (const p of this.known) if(p.slice(0,p.lastIndexOf('/'))===prefix)this.known.delete(p);
    const files=result.files.filter(name=>name!=='0'.repeat(32)).map(name=>{if(name.includes('/'))throw Error('Unexpected filename in listing.');const path=`${prefix}/${name}`;safePath(path);this.known.add(path);return path;});
    return this.includeSavedCopies({files,dirs:dir?[]:root.dirs.filter(p=>!['uncategorized','bin','original','thumb'].includes(p.toLowerCase()))},prefix);
  }
  async config() {await this.identity();return parseConfig(this.textResponse(await this.request(this.host,'GET','/getFile',{path:'config.ini'})));}
  async inventory() {
    const folders=[],files=[],queue=[''],seen=new Set();
    while(queue.length) {
      const dir=queue.shift();
      if(seen.has(dir))continue;
      if(seen.size>=256 || dir.split('/').length>8)throw Error('The frame folder tree is too large to load.');
      seen.add(dir);safePath(dir,true);
      const listing=await this.list(dir);
      folders.push(dir);
      for(const path of listing.files)files.push({path,folder:dir});
      for(const child of listing.dirs) {
        if(child.includes('/'))throw Error('Unexpected folder name from the frame.');
        queue.push(dir?`${dir}/${child}`:child);
      }
    }
    return {folders,files};
  }
  folderName(name) {
    if(typeof name!=='string'||name!==name.trim()||!name||name.length>64||/[<>:"/\\|?*\x00-\x1f]/.test(name)||['.','..','photos','uncategorized','bin','original','thumb'].includes(name.toLowerCase()))throw Error('Use a folder name of 1–64 characters without path separators or reserved names.');
    return name;
  }
  async folderRoot() {
    await this.identity();
    return parseFiles((await this.request(this.host,'GET','/getFileList',{dir:'photos'})).toString());
  }
  async folderFiles(name) {
    const queue=[`photos/${name}`],files=[];let checked=0;
    while(queue.length) {
      const dir=queue.shift();
      if(++checked>256||dir.split('/').length>10)throw Error('Folder is too large to manage safely.');
      const listing=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(dir)})).toString());
      for(const entry of [...listing.files,...listing.dirs]) {
        safePath(entry);if(entry.includes('/'))throw Error('Invalid folder listing.');
      }
      for(const file of listing.files)files.push(`${dir}/${file}`);
      if(files.length>10000)throw Error('Folder has too many files.');
      for(const child of listing.dirs)queue.push(`${dir}/${child}`);
    }
    return files.sort();
  }
  async manageFolder(action, name, newName, expectedPaths) {
    let resumeConfig=null;
    this.folderName(name);
    if(!['create','rename','remove'].includes(action))throw Error('Unknown folder action.');
    if(action==='rename')this.folderName(newName);
    const root=await this.folderRoot();
    const exists=n=>root.dirs.some(v=>v.toLowerCase()===n.toLowerCase());
    if(action==='create'&&exists(name)||action==='rename'&&exists(newName))throw Error('A folder with that name already exists. Nothing was changed.');
    if(action!=='create'&&!root.dirs.includes(name))throw Error('Choose an existing folder.');
    if(action==='create') {
      // Category creation uses the protocol's NUL marker in each asset directory.
      for(const kind of ['bin','original','thumb']) {
        await this.request(this.host,'PUT','/upload',{dir:encodePath(`photos/${name}/${kind}`),md5:'0'.repeat(32),checkSum:'0',refreshNow:'false',isDefaultFile:'false'},Buffer.from([0]));
      }
    } else {
      const inventory=await this.inventory();
      const photos=inventory.files.filter(f=>f.folder===name).map(f=>f.path).sort();
      if(!Array.isArray(expectedPaths)||JSON.stringify([...expectedPaths].sort())!==JSON.stringify(photos))throw Error('Folder contents changed. Reopen the folder dialog before continuing.');
      const files=await this.folderFiles(name), snapshots=[];let total=0;
      for(const path of photos)if(!files.includes(path))files.push(path);
      if(action==='rename')for(const path of files) {
        const bytes=await this.request(this.host,'GET','/getFile',{path:encodePath(path)});
        total+=bytes.length;if(total>100*1024*1024)throw Error('Folder exceeds the rename verification limit. Move photos in smaller batches instead.');
        snapshots.push({path,length:bytes.length,hash:createHash('sha256').update(bytes).digest('hex')});
      }
      const config=await this.config(), saved=await this.readPlaylist(config.sdcardMode===0);
      const prefix=`photos/${name}/`, affected=saved.paths.some(p=>p.startsWith(prefix));
      const remap=p=>p.startsWith(prefix)?`photos/${newName}/`+p.slice(prefix.length):p;
      await this.identity();
      if(affected&&config.sdcardMode===1)await this.setConfig({sdcardMode:0});
      if(action==='remove') {
        if(affected)await this.writePlaylist(saved.paths.filter(p=>!p.startsWith(prefix)));
        await this.request(this.host,'DELETE','/deleteFile',{'Content-Type':'text/plain; charset=UTF-8'},Buffer.from(`photos/${name}`));
      } else {
        await this.request(this.host,'PUT','/moveFile',{from:encodePath(`photos/${name}`),to:encodePath(`photos/${newName}`)});
        for(const entry of snapshots) {
          const bytes=await this.request(this.host,'GET','/getFile',{path:encodePath(remap(entry.path))});
          if(bytes.length!==entry.length||createHash('sha256').update(bytes).digest('hex')!==entry.hash)throw Error('Folder rename could not be verified. Playback remains paused; refresh before retrying.');
        }
        if(affected)await this.writePlaylist(saved.paths.map(remap));
      }
      const key=this.deviceKey();
      this.savedCopies=this.savedCopies.flatMap(copy=>copy.device!==key||!copy.path.startsWith(prefix)?[copy]:action==='remove'?[]:[{...copy,path:remap(copy.path)}]);
      if(this.onCopiesChanged)await this.onCopiesChanged(this.savedCopies);
      this.known.clear();
      if(action==='rename'&&affected&&config.sdcardMode===1)resumeConfig=config;
    }
    // Invalidate only the known directory-list cache, then verify the root.
    try {await this.request(this.host,'DELETE','/deleteFile',{'Content-Type':'text/plain; charset=UTF-8'},Buffer.from('photos/filelist.bat'));}catch(e){if(!/HTTP 40[04]/.test(e.message))throw e;}
    const after=await this.folderRoot();
    if(action==='remove'?after.dirs.includes(name):!after.dirs.includes(action==='rename'?newName:name)||action==='rename'&&after.dirs.includes(name))throw Error('Folder change was not verified. Refresh before retrying.');
    if(action==='create') {
      const listing=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(`photos/${name}`)})).toString());
      if(!['bin','original','thumb'].every(kind=>listing.dirs.includes(kind)))throw Error('Folder creation incomplete. Refresh before retrying.');
      this.filesystem=true;
    }
    if(resumeConfig)await this.setConfig(resumeConfig);
    return {verified:true,folder:action==='remove'?'':action==='rename'?newName:name,config:await this.config()};
  }
  async readPlaylist(allowMissing=false) {
    let bytes;
    try {bytes=await this.request(this.host,'GET','/getFile',{path:'playlist.bat'});}
    catch(e) {if(allowMissing && /HTTP 40[04]/.test(e.message))return {paths:[],exists:false};throw e;}
    const paths=this.textResponse(bytes).replace(/^\uFEFF/,'').replace(/\0+$/,'').split(/\r?\n/).map(s=>s.trim()).filter(Boolean);
    if(paths.length>1000)throw Error('The saved playlist exceeds 1000 photos.');
    for(const path of paths)safePath(path);
    return {paths,exists:true};
  }
  async playlist() {
    const config=await this.config();
    const saved=await this.readPlaylist(config.sdcardMode===0);
    return {...saved,config,...await this.inventory()};
  }
  async writePlaylist(paths) {
    await this.request(this.host,'PUT','/syncCarouselList',{'Content-Type':'text/plain; charset=UTF-8'},Buffer.from(paths.join('\n')));
    const readback=await this.readPlaylist();
    if(JSON.stringify(readback.paths)!==JSON.stringify(paths))throw Error('Playlist read-back differs. Playback settings were not changed.');
  }
  async savePlaylist(paths, interval, shuffle, {playing, expectedPaths}={}) {
    this.assertFiles(paths);
    if(!Number.isInteger(interval)||interval<1||interval>10080||typeof shuffle!=='boolean'||typeof playing!=='boolean')throw Error('Choose a valid slideshow interval, order and playback mode.');
    if(!this.cipher)throw Error('Frame protocol support unavailable. Restart the helper before saving slideshow settings.');
    await this.identity();
    await this.inventory();this.assertFiles(paths);
    if(expectedPaths!==undefined) {
      const before=await this.config(),saved=await this.readPlaylist(before.sdcardMode===0);
      if(!Array.isArray(expectedPaths)||JSON.stringify(saved.paths)!==JSON.stringify(expectedPaths))throw Error('The playlist changed on the frame. Reopen it before saving.');
    }
    await this.writePlaylist(paths);
    const result=await this.setConfig({interval,order:shuffle?'random':'sequential',sdcardMode:playing?1:0});
    return {...result,paths};
  }
  async move(paths, destination) {
    this.assertFiles(paths);safePath(destination,true);
    const inventory=await this.inventory();
    if(!inventory.folders.includes(destination))throw Error('Choose an existing frame folder.');
    this.assertFiles(paths);await this.identity();
    const before=await this.config(),saved=await this.readPlaylist(before.sdcardMode===0);
    const plan=[],remaps=[],pending=new Map(),hash=b=>createHash('sha256').update(b).digest('hex');
    const stem=s=>s.replace(/\.(jpe?g|png|webp|bmp|tiff?)$/i,'').replace(/_f13$/,'').replace(/_thumb$/,'');
    const load=path=>this.request(this.host,'GET','/getFile',{path:encodePath(path)},Buffer.alloc(0),{maxBytes:6_000_000});
    const missing=async path=>{try {await load(path);return false;}catch(e){if(/HTTP 40[04]/.test(e.message))return true;throw e;}};
    for(const from of [...new Set(paths)]) {
      const item=inventory.files.find(f=>f.path===from);
      if(!item)throw Error('A selected photo is no longer on the frame. Refresh before moving.');
      if(item.folder===destination)continue;
      const name=from.split('/').at(-1),id=stem(name);
      const to=this.filesystem?`photos/${destination||'uncategorized'}/bin/${name}`:`${destination}/${name}`;
      const originalPrefix=`photos/${item.folder||'uncategorized'}`;
      const newPrefix=`photos/${destination||'uncategorized'}`;
      const assets=[{from,to,panel:true}];
      for(const kind of ['original','thumb']) {
        const dir=`${originalPrefix}/${kind}`;
        let listing;
        try {listing=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(dir)})).toString());}
        catch(e){if(!/HTTP 40[04]/.test(e.message))throw e;listing={files:[]};}
        const names=listing.files.filter(n=>!n.includes('/')&&stem(n)===id);
        // Standard Bigme companions can be omitted from listings too. Probe
        // their exact manufacturer filename before assuming they are absent.
        if(!names.includes(id+'.jpg')) {
          if(!await missing(`${dir}/${id}.jpg`))names.push(id+'.jpg');
        }
        for(const leaf of names)assets.push({from:`${dir}/${leaf}`,to:`${newPrefix}/${kind}/${leaf}`,panel:false});
      }
      for(const asset of assets) {
        safePath(asset.from);safePath(asset.to);
        if(pending.has(asset.to))throw Error('Two selected photos have the same destination filename. Nothing was moved.');
        pending.set(asset.to,true);
        if(!await missing(asset.to))throw Error('A destination file already exists. Nothing was overwritten or moved.');
        const bytes=await load(asset.from);
        if(asset.panel&&(bytes.length!==960000||bytes.some(v=>![0,1,2,3,5,6].includes(v>>4)||![0,1,2,3,5,6].includes(v&15))))throw Error('A selected photo has invalid F13 image data. Nothing was moved.');
        plan.push({...asset,length:bytes.length,sha256:hash(bytes)});
      }
    }
    if(!plan.length)throw Error('The selected photos are already in that folder.');
    const affected=saved.paths.some(p=>plan.some(a=>a.panel&&a.from===p));
    if(affected&&before.sdcardMode===1&&!this.cipher)throw Error('Pause the slideshow before moving photos in its playlist.');
    let paused=false,started=false,playlistUpdated=false;
    const updatePlaylist=async()=>{
      if(!affected||!remaps.length)return;
      const current=await this.readPlaylist();
      if(JSON.stringify(current.paths)!==JSON.stringify(saved.paths))throw Error('The slideshow playlist changed during the move. Reopen it to update its photo references.');
      const mapping=new Map(remaps.map(m=>[m.from,m.to]));
      await this.writePlaylist(saved.paths.map(p=>mapping.get(p)??p));playlistUpdated=true;
    };
    try {
      if(affected&&before.sdcardMode===1){await this.setConfig({sdcardMode:0});paused=true;}
      for(const asset of plan) {
        await this.identity();started=true;
        // Official K.e: PUT /moveFile, URL-encoded full from/to paths, no body.
        await this.request(this.host,'PUT','/moveFile',{from:encodePath(asset.from),to:encodePath(asset.to)});
        const stored=await load(asset.to);
        if(stored.length!==asset.length||hash(stored)!==asset.sha256||!await missing(asset.from))throw Error('A moved file could not be verified at both locations.');
        if(asset.panel) {
          remaps.push({from:asset.from,to:asset.to});this.known.delete(asset.from);this.known.add(asset.to);
          const device=this.deviceKey();
          this.savedCopies=this.savedCopies.filter(c=>c.device!==device||c.path!==asset.from);
          await this.rememberCopy(asset.to,stored);
        }
      }
      await updatePlaylist();
      if(paused){await this.setConfig({sdcardMode:1});paused=false;}
      return {verified:true,moved:remaps,destination,playlistUpdated,config:await this.config()};
    } catch(e) {
      if(!started&&!paused)throw e;
      if(!playlistUpdated)try {await updatePlaylist();}catch { /* Leave playback paused if references cannot be verified. */ }
      return {verified:false,moved:remaps,destination,playlistUpdated,error:`Move incomplete. ${remaps.length} photo paths were verified in the destination.${paused?' The slideshow was paused for the move; check its current mode before resuming.':''} ${e.message} Refresh both folders before retrying.`};
    }
  }
  assertFiles(paths) {if (!Array.isArray(paths) || !paths.length || paths.length>1000 || paths.some(p => !this.known.has(p))) throw Error('Choose files from a refreshed frame listing.');}
  async image(path, thumbnail=false) {
    this.assertFiles([path]); await this.identity();
    const physical=/^(photos\/[^/]+)\/bin\/([^/]+)$/.exec(path);
    const name=path.slice(path.lastIndexOf('/')+1);
    const stem=s=>s.replace(/\.(jpe?g|png|webp|bmp|tiff?)$/i,'').replace(/_f13$/,'').replace(/_thumb$/,'');
    const candidates=[];
    // Enumerate siblings rather than guessing extensions or trusting arbitrary
    // browser paths. Older F13 firmware stores JPEG originals and thumbnails
    // separately from the panel payload.
    const prefix=physical?physical[1]:`photos/${path.slice(0,path.lastIndexOf('/')) || 'uncategorized'}`;
    if(physical && this.savedCopies.some(c=>c.device===this.deviceKey() && c.path===path)) {
      // The listing omission affects JPEG siblings too. Their paths belong to
      // our verified bundle, so they can be read without directory enumeration.
      for(const kind of (thumbnail?['thumb','original']:['original'])) candidates.push({path:`${prefix}/${kind}/${stem(name)}.jpg`,kind});
    }
    for (const kind of (thumbnail?['thumb','original']:['original'])) {
      const dir=`${prefix}/${kind}`;
      try {
        const listing=parseFiles((await this.request(this.host,'GET','/getFileList',{dir:encodePath(dir)})).toString());
        for(const file of listing.files) if(!file.includes('/') && stem(file)===stem(name)) candidates.push({path:`${dir}/${file}`,kind});
      } catch(e) {if(!/HTTP 40[04]/.test(e.message))throw e;}
    }
    candidates.push({path,kind:'panel'});
    for(const candidate of candidates) {
      let bytes;
      try {bytes=await this.request(this.host,'GET','/getFile',{path:encodePath(candidate.path)});}
      catch(e) {if(/HTTP 40[04]/.test(e.message))continue;throw e;}
      const image=bytes[0]===0xff && bytes[1]===0xd8 || bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])) || bytes.toString('ascii',0,2)==='BM' || bytes.toString('ascii',0,4)==='RIFF' && bytes.toString('ascii',8,12)==='WEBP' || ['II*\0','MM\0*'].includes(bytes.toString('ascii',0,4));
      const packed=candidate.kind==='panel' && bytes.length===960000 && bytes.every(v=>[0,1,2,3,5,6].includes(v>>4) && [0,1,2,3,5,6].includes(v&15));
      if(image || packed)return {bytes:bytes.toString('base64'),format:packed?'f13':'image',source:candidate.kind,path};
    }
    throw Error('The frame did not return a readable photo. Wake it and retry. This firmware may list files without exposing their image data.');
  }
  async upload(bytes, {copy=false, processed=false, original=null, thumbnail=null}={}) {
    await this.identity();
    if (!Buffer.isBuffer(bytes) || bytes.length!==960000 || bytes.some(v => ![0,1,2,3,5,6].includes(v>>4) || ![0,1,2,3,5,6].includes(v&15))) throw Error('Expected a 960,000-byte six-ink F13 image.');
    const jpeg=b=>Buffer.isBuffer(b) && b.length>=4 && b[0]===255 && b[1]===216 && b[2]===255 && b[b.length-2]===255 && b[b.length-1]===217;
    if ((original!==null || thumbnail!==null) && (!jpeg(original) || !jpeg(thumbnail) || original.length>5_000_000 || thumbnail.length>512_000)) throw Error('Provide both a valid JPEG gallery image and thumbnail.');
    // Keep the vendor's 32-hex identity + _f13 naming. A JPEG comment makes a
    // distinct copy without altering its pixels, so its MD5 remains authentic.
    if (original && copy) {
      const comment=Buffer.from(`Bigme Studio ${processed?'postprocessed':'copy'} ${randomBytes(16).toString('hex')}`);
      const marker=Buffer.alloc(4);marker[0]=255;marker[1]=254;marker.writeUInt16BE(comment.length+2,2);
      original=Buffer.concat([original.subarray(0,2),marker,comment,original.subarray(2)]);
    }
    const stem=createHash('md5').update(original??bytes).update(!original && copy?randomBytes(16):Buffer.alloc(0)).digest('hex');
    const name=stem+'_f13', trace={time:new Date().toISOString(),transport:'vendor-stream-6144',host:this.host,device:this.deviceKey(),processed,firmware:this.device.firmware,sdcard:this.device.sdcard,assets:[]};
    try {
      await this.list(''); // Discover actual storage before writing anything.
      const assets=original?[
        {dir:'photos/uncategorized/original',name:stem+'.jpg',bytes:original},
        {dir:'photos/uncategorized/thumb',name:stem+'.jpg',bytes:thumbnail},
      ]:[];
      // This is panel binary data, not a JPEG renamed to .bin. The vendor wire
      // name is <md5>_f13 in the bin directory (no .bin extension).
      assets.push({dir:this.filesystem?'photos/uncategorized/bin':'',name,bytes});
      for (const asset of assets) {
        const entry={dir:asset.dir,name:asset.name,length:asset.bytes.length};trace.assets.push(entry);
        const headers={dir:encodePath(asset.dir),md5:asset.name,refreshNow:'false'};
        entry.precheck=(await this.request(this.host,'PUT','/preCheckUpload',headers)).toString().trim();
        if (!entry.precheck.replaceAll('\0','').trim()) throw Error('The frame returned an empty upload-preparation response. No payload was sent for this asset. Check the frame storage path before retrying.');
        if (/stop send|error|fail/i.test(entry.precheck)) throw Error('Frame refused upload preparation. No payload was sent for this asset.');
        if (copy && /file exist/i.test(entry.precheck)) throw Error('The frame reported a copy-name collision. No image was overwritten.');
        if (!/file exist/i.test(entry.precheck)) {
          await delay(100);
          entry.checkSum=String(asset.bytes.reduce((a,b)=>(a+b)&255,0));
          entry.ack=(await this.request(this.host,'PUT','/upload',{md5:asset.name,checkSum:entry.checkSum,refreshNow:'false',isDefaultFile:'false',...(asset.dir?{dir:encodePath(asset.dir)}:{})},asset.bytes)).toString().trim();
          if (!entry.ack.replaceAll('\0','').trim()) throw Error('The payload was sent, but the frame returned no upload acknowledgement. Check the frame library before retrying.');
          if (/stop send|error|fail/i.test(entry.ack)) throw Error('Frame reported an upload failure. Check its file list before retrying.');
        }
      }
      const listing=await this.list('');trace.readback=listing.files;
      let path=listing.files.find(p=>p.endsWith('/'+name) || this.filesystem && p.endsWith('/'+stem));
      trace.listed=!!path;
      if (!path) {
        // A directory listing alone cannot distinguish a stale index from a
        // missing write. Read the exact requested destinations, then a random
        // nonexistent control path to detect firmware that ignores the path.
        trace.fileChecks=[];
        for(const asset of assets) {
          const target=(asset.dir?asset.dir+'/':'')+asset.name;
          const check={path:target,expectedBytes:asset.bytes.length};trace.fileChecks.push(check);
          try {
            const stored=await this.request(this.host,'GET','/getFile',{path:encodePath(target)},Buffer.alloc(0),{timeout:10000,maxBytes:6_000_000});
            check.receivedBytes=stored.length;check.exact=stored.equals(asset.bytes);
            check.sha256=createHash('sha256').update(stored).digest('hex');
          } catch(e) {check.error=e.message;}
        }
        const control=assets.at(-1), missing=(control.dir?control.dir+'/':'')+'studio_missing_'+randomBytes(8).toString('hex')+'_f13';
        try {
          const stored=await this.request(this.host,'GET','/getFile',{path:encodePath(missing)},Buffer.alloc(0),{timeout:10000,maxBytes:6_000_000});
          trace.missingControl={receivedBytes:stored.length,matchesPanel:stored.equals(bytes)};
        } catch(e) {trace.missingControl={error:e.message};}
        const exact=trace.fileChecks.filter(c=>c.exact).length;
        if(exact===assets.length && /HTTP 40[04]/.test(trace.missingControl.error??'')) {
          const panel=assets.at(-1);
          path=(panel.dir?panel.dir:'')+'/'+panel.name;
          this.known.add(path);
          trace.verification='exact-files';
        }else throw Error(`Upload acknowledged, but the file was not found on read-back. Exact file checks: ${exact}/${assets.length}. Do not retry until you check the frame.`);
      }
      await this.rememberCopy(path,bytes);
      trace.verified=true;
      return {name,path,processed,verified:true,listed:trace.listed,verification:trace.verification??'listing'};
    } catch(e) {trace.error=e.message;throw e;}
    finally {if(this.onUploadTrace)try {await this.onUploadTrace(trace);} catch { /* Diagnostics must not change the transfer result. */ }}
  }
  async staticImage(path) {
    this.assertFiles([path]); await this.identity();
    // Stop automatic playback before requesting a refresh of an existing file.
    await this.setConfig({sdcardMode:0});
    const at=path.lastIndexOf('/'), dir=path.slice(0,at), file=path.slice(at+1);
    const md5=file.endsWith('_f13')?file:file+'_f13';
    const ack=(await this.request(this.host,'PUT','/preCheckUpload',{dir:encodePath(dir),md5,refreshNow:'true'})).toString().trim();
    if(!/file exist/i.test(ack))throw Error('Slideshow stopped, but the frame did not confirm the selected image refresh. Check the display before retrying.');
    return {verified:true,refreshRequested:true,path,config:await this.config()};
  }
  async remove(paths) {
    this.assertFiles(paths);await this.identity();
    paths=[...new Set(paths)];
    const folders=new Map(), attempted=[], removed=[];
    for(const path of paths) {
      const dir=path.slice(0,path.lastIndexOf('/'));
      const category=this.filesystem ? /^photos\/([^/]+)\/bin$/.exec(dir)?.[1] : dir;
      if(category==null)throw Error('Deleted path cannot be verified against a known photo category.');
      folders.set(dir,category==='uncategorized'?'':category);
    }
    const headers={'Content-Type':'text/plain; charset=UTF-8'};
    let failure;
    // deleteFile takes one literal path, unlike syncCarouselList's line list.
    // Never retry a write automatically, including after a timeout.
    try {
      for(const path of paths) {
        attempted.push(path);
        if(this.filesystem) {
          // A stale index may still contain photos removed by an earlier
          // request. Confirm their absence without sending another deletion.
          try {await this.request(this.host,'GET','/getFile',{path:encodePath(path)});}
          catch(e){if(/HTTP 40[04]/.test(e.message))continue;throw e;}
        }
        await this.request(this.host,'DELETE','/deleteFile',headers,Buffer.from(path));
      }
    } catch(e) {failure=e;}
    const affected=new Set(attempted.map(p=>p.slice(0,p.lastIndexOf('/'))));
    const listings=new Map();
    for(const dir of affected) {
      // Firmware keeps a filelist.bat in each physical asset directory. A
      // successful deletion alone does not invalidate that cached listing.
      if(this.filesystem)try {
        await this.request(this.host,'DELETE','/deleteFile',headers,Buffer.from(`${dir}/filelist.bat`));
      }catch(e){if(!/HTTP 40[04]/.test(e.message))failure??=e;}
      try {listings.set(dir,await this.list(folders.get(dir)));}
      catch(e){failure??=e;}
    }
    for(const path of attempted) {
      const listing=listings.get(path.slice(0,path.lastIndexOf('/')));
      if(!listing)continue;
      let missing=!listing.files.includes(path);
      if(this.filesystem) {
        // Check the exact file as well: neither HTTP 200 on DELETE nor an
        // empty/cached folder listing proves that the bytes were removed.
        try {
          await this.request(this.host,'GET','/getFile',{path:encodePath(path)});
          missing=false;
        }catch(e){
          if(/HTTP 40[04]/.test(e.message)) {
            missing=true;
            if(listing.files.includes(path))failure??=Error('Files were removed, but the frame folder listing is still out of date.');
          } else {failure??=e;missing=false;}
        }
      }
      if(missing) {removed.push(path);this.known.delete(path);}
    }
    if(removed.length) {
      const device=this.deviceKey();
      this.savedCopies=this.savedCopies.filter(c=>c.device!==device||!removed.includes(c.path));
      if(this.onCopiesChanged)try {await this.onCopiesChanged(this.savedCopies);}catch { /* The current session retains the verified result. */ }
    }
    if(failure||removed.length!==paths.length)throw Error(`Deletion incomplete: ${removed.length}/${paths.length} photo removals verified. ${failure?.message??'The frame still returns some selected files.'} Refresh before retrying.`);
    return {verified:true,removed};
  }
  async slideshow(paths, interval, shuffle) {
    this.assertFiles(paths);
    if (!Number.isInteger(interval) || interval<1 || interval>10080 || typeof shuffle!=='boolean') throw Error('Use an interval of 1-10080 minutes (up to 1 week).');
    if (!this.cipher) throw Error('Frame protocol support unavailable. Restart the helper before changing slideshow settings.');
    await this.identity();
    await this.request(this.host,'PUT','/syncCarouselList',{'Content-Type':'text/plain; charset=UTF-8'},Buffer.from(paths.join('\n')));
    const readback=this.textResponse(await this.request(this.host,'GET','/getFile',{path:'playlist.bat'})).trim().split(/\r?\n/).filter(Boolean);
    if (JSON.stringify(readback)!==JSON.stringify(paths)) throw Error('Playlist read-back differs. Slideshow start was not sent.');
    return this.setConfig({interval,sdcardMode:1,order:shuffle?'random':'sequential'});
  }
  async stop() {await this.identity();return this.setConfig({sdcardMode:0});}
  async setConfig(config) {
    if (!this.cipher) throw Error('Frame protocol support unavailable. Restart the helper before changing slideshow settings.');
    // Some firmware replaces the configuration instead of merging a partial
    // update. Always read first and preserve interval/order when pausing.
    let before;
    try {before=await this.config();}
    catch(e) {throw Error(`Could not read the current slideshow settings. No settings were sent. ${e.message}`);}
    if (config.sdcardMode===0 && Object.keys(config).length===1 && before.sdcardMode===0) return {verified:true,config:before};
    const desired={...before,...config};
    // Starting playback must have known, valid timing and order. Unknown paused
    // fields are never filled with guessed defaults by the helper.
    parseConfig(JSON.stringify(desired));
    await this.request(this.host,'PUT','/setCarouselConfig',{'Content-Type':'text/plain; charset=UTF-8'},Buffer.from(this.cipher.encrypt(desired)));
    let actual;
    try {actual=await this.config();}
    catch(e) {throw Error(`The ${config.sdcardMode===0?'pause':'settings'} command was sent, but the saved mode could not be verified. Refresh the frame settings before retrying. ${e.message}`);}
    if (Object.entries(config).some(([k,v])=>actual[k]!==v)) throw Error('Settings acknowledged but read-back differs. Check the frame before retrying.');
    return {verified:true,config:actual};
  }
}
