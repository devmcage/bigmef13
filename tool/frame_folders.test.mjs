import test from 'node:test';
import assert from 'node:assert/strict';
import {F13Client} from './frame_protocol.mjs';
import {createHash} from 'node:crypto';

const photo='photos/Portrait/bin/'+ 'a'.repeat(32)+'_f13';
function fixture({ignoreCreate=false,badRename=false}={}) {
  const dirs=new Set(['photos']);
  for(const name of ['uncategorized','Portrait'])for(const kind of ['bin','original','thumb']) {
    dirs.add(`photos/${name}`);dirs.add(`photos/${name}/${kind}`);
  }
  const files=new Map([[photo,Buffer.alloc(960000,0x11)],['photos/Portrait/original/a.jpg',Buffer.from([255,216,255,217])]]);
  let paths=[photo],config={interval:720,order:'random',sdcardMode:1};const writes=[];
  const request=async(host,method,url,h={},body=Buffer.alloc(0))=>{
    if(method!=='GET')writes.push({method,url,h,body});
    if(url==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:'F13-FOLDER-TEST',fwVersion:'TEST'}));
    if(url==='/getFileList') {
      const dir=decodeURIComponent(h.dir);
      if(dir==='')throw Error('Frame returned HTTP 400.');
      if(!dirs.has(dir))throw Error('Frame returned HTTP 404.');
      const prefix=dir+'/';
      return Buffer.from([...dirs].filter(v=>v.startsWith(prefix)&&!v.slice(prefix.length).includes('/')).map(v=>'dir:'+v.slice(prefix.length)).concat(
        [...files.keys()].filter(v=>v.startsWith(prefix)&&!v.slice(prefix.length).includes('/')).map(v=>'file:'+v.slice(prefix.length))).join('\n'));
    }
    if(url==='/getFile') {
      const path=decodeURIComponent(h.path);
      if(path==='config.ini')return Buffer.from(JSON.stringify(config));
      if(path==='playlist.bat')return Buffer.from(paths.join('\n'));
      if(!files.has(path))throw Error('Frame returned HTTP 404.');
      return files.get(path);
    }
    if(url==='/upload') {
      assert.equal(method,'PUT');assert.deepEqual(body,Buffer.from([0]));assert.equal(h.md5,'0'.repeat(32));assert.equal(h.refreshNow,'false');
      if(!ignoreCreate){const dir=decodeURIComponent(h.dir);dirs.add(dir);dirs.add(dir.slice(0,dir.lastIndexOf('/')));files.set(dir+'/'+h.md5,body);}
    } else if(url==='/moveFile') {
      const from=decodeURIComponent(h.from),to=decodeURIComponent(h.to);
      for(const path of [...dirs])if(path===from||path.startsWith(from+'/')){dirs.delete(path);dirs.add(to+path.slice(from.length));}
      for(const [path,bytes] of [...files])if(path.startsWith(from+'/')){files.delete(path);files.set(to+path.slice(from.length),badRename?Buffer.from('bad'):bytes);}
    } else if(url==='/deleteFile') {
      const path=body.toString();for(const key of [...files.keys()])if(key===path||key.startsWith(path+'/'))files.delete(key);
      for(const dir of [...dirs])if(dir===path||dir.startsWith(path+'/'))dirs.delete(dir);
    } else if(url==='/syncCarouselList')paths=body.toString().split('\n').filter(Boolean);
    else if(url==='/setCarouselConfig')config=JSON.parse(body.toString());
    else throw Error('Unexpected request '+url);
    return Buffer.from('ok');
  };
  const savedCopies=[{device:createHash('sha256').update('F13-FOLDER-TEST').digest('hex'),path:photo,sha256:createHash('sha256').update(files.get(photo)).digest('hex')}];
  const client=new F13Client({request,cipher:{encrypt:JSON.stringify,decrypt:JSON.parse},savedCopies});
  return {client,files,dirs,writes,get config(){return config;},get paths(){return paths;}};
}

test('create initializes all three asset directories and verifies them without photos or playback writes',async()=>{
  const f=fixture();await f.client.connect('10.77.0.10');
  const result=await f.client.manageFolder('create','Family photos');assert.equal(result.verified,true);
  assert.ok(['bin','original','thumb'].every(kind=>f.dirs.has('photos/Family photos/'+kind)));
  assert.equal(f.config.sdcardMode,1);assert.deepEqual(f.paths,[photo]);
  assert.equal(f.writes.filter(w=>w.url==='/upload').length,3);
  assert.deepEqual((await f.client.list('Family photos')).files,[]);
});
test('rename verifies all assets, updates playlist and catalog and preserves active playback',async()=>{
  const f=fixture();await f.client.connect('10.77.0.10');
  await f.client.manageFolder('rename','Portrait','People',[photo]);
  assert.ok(!f.dirs.has('photos/Portrait'));assert.ok(f.dirs.has('photos/People'));
  assert.equal(f.files.get('photos/People/original/a.jpg').length,4);
  assert.deepEqual(f.paths,[photo.replace('/Portrait/','/People/')]);
  assert.equal(f.client.savedCopies[0].path,f.paths[0]);assert.equal(f.config.sdcardMode,1);
});
test('remove deletes a confirmed category, prunes playlist and remembered copies and leaves playback paused',async()=>{
  const f=fixture();await f.client.connect('10.77.0.10');
  await f.client.manageFolder('remove','Portrait',undefined,[photo]);
  assert.ok(!f.dirs.has('photos/Portrait'));assert.deepEqual(f.paths,[]);assert.equal(f.config.sdcardMode,0);
  assert.deepEqual(f.client.savedCopies,[]);assert.ok(f.dirs.has('photos/uncategorized'));
});
test('protected names, collisions and stale folder snapshots are rejected before writes',async()=>{
  const f=fixture();await f.client.connect('10.77.0.10');
  for(const name of ['','photos','uncategorized','../outside','a/b','a\\b','Portrait\n'])await assert.rejects(f.client.manageFolder('remove',name,undefined,[]));
  await assert.rejects(f.client.manageFolder('create','portrait'),/already exists/);
  await assert.rejects(f.client.manageFolder('rename','Portrait','uncategorized',[photo]));
  await assert.rejects(f.client.manageFolder('remove','Portrait',undefined,[]),/contents changed/);
  assert.equal(f.writes.length,0);
});
test('HTTP success alone never verifies creation; failed rename verification never resumes playback',async()=>{
  let f=fixture({ignoreCreate:true});await f.client.connect('10.77.0.10');
  await assert.rejects(f.client.manageFolder('create','Missing'),/not verified/);
  f=fixture({badRename:true});await f.client.connect('10.77.0.10');
  await assert.rejects(f.client.manageFolder('rename','Portrait','People',[photo]),/could not be verified/);
  assert.equal(f.config.sdcardMode,0);
  assert.equal(f.writes.filter(w=>w.url==='/moveFile').length,1);
});
