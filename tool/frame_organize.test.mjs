import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {F13Client} from './frame_protocol.mjs';

const a='a'.repeat(32),b='b'.repeat(32);
const first=`photos/uncategorized/bin/${a}_f13`,second=`photos/Portrait/bin/${b}_f13`;
const panel=Buffer.alloc(960000,0x11),jpeg=Buffer.from([255,216,255,217]);
function fixture({playing=true,missingPlaylist=false,omit=false,failAsset=null}={}) {
  const files=new Map([
    [first,panel],[`photos/uncategorized/original/${a}.jpg`,jpeg],[`photos/uncategorized/thumb/${a}.jpg`,jpeg],
    [second,panel],
  ]);
  let paths=[second,first],config={interval:720,order:'sequential',sdcardMode:playing?1:0};
  const calls=[],catalog=[];
  const request=async(host,method,path,headers={},body=Buffer.alloc(0))=>{
    calls.push({method,path,headers,body});
    if(path==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:'F13-ORGANIZE',fwVersion:'2.2.8'}));
    if(path==='/getFileList') {
      const dir=decodeURIComponent(headers.dir);
      if(dir==='')throw Error('Frame returned HTTP 400.');
      if(dir==='photos')return Buffer.from('dir:uncategorized\ndir:Portrait\ndir:Family albums');
      if(/^photos\/[^/]+$/.test(dir))return Buffer.from('dir:bin\ndir:original\ndir:thumb');
      return Buffer.from([...files.keys()].filter(f=>f.slice(0,f.lastIndexOf('/'))===dir&&!(omit&&f.endsWith('_f13'))).map(f=>'file:'+f.split('/').at(-1)).join('\n'));
    }
    if(path==='/getFile') {
      const file=decodeURIComponent(headers.path);
      if(file==='config.ini')return Buffer.from(JSON.stringify(config));
      if(file==='playlist.bat') {
        if(missingPlaylist)throw Error('Frame returned HTTP 400.');
        return Buffer.from(paths.join('\r\n'));
      }
      if(!files.has(file))throw Error('Frame returned HTTP 404.');
      return files.get(file);
    }
    if(path==='/moveFile') {
      assert.equal(method,'PUT');assert.equal(body.length,0);
      const from=decodeURIComponent(headers.from),to=decodeURIComponent(headers.to);
      if(from===failAsset)throw Error('Frame timed out.');
      assert.ok(files.has(from));assert.ok(!files.has(to));
      files.set(to,files.get(from));files.delete(from);return Buffer.from('move OK');
    }
    if(path==='/syncCarouselList') {assert.equal(method,'PUT');paths=body.toString().split('\n').filter(Boolean);missingPlaylist=false;return Buffer.from('ok');}
    if(path==='/setCarouselConfig') {assert.equal(method,'PUT');config=JSON.parse(body.toString());return Buffer.from('ok');}
    throw Error('Unexpected request '+path);
  };
  const savedCopies=omit?[first,second].map(path=>({path,device:createHash('sha256').update('F13-ORGANIZE').digest('hex'),sha256:createHash('sha256').update(panel).digest('hex')})):[];
  const client=new F13Client({request,cipher:{encrypt:JSON.stringify,decrypt:JSON.parse},savedCopies,onCopiesChanged:v=>catalog.push(structuredClone(v))});
  return {client,calls,files,catalog,request,get paths(){return paths;},get config(){return config;},setPaths:v=>{paths=v;}};
}

test('playlist reads the saved frame order, inventory and playback mode without writes',async()=>{
  const f=fixture();await f.client.connect('10.77.0.93');
  const result=await f.client.playlist();
  assert.deepEqual(result.paths,[second,first]);
  assert.deepEqual(result.folders,['','Portrait','Family albums']);
  assert.equal(result.config.sdcardMode,1);assert.equal(result.files.length,2);
  assert.ok(f.calls.every(c=>c.method==='GET'));
});
test('saving edited playlist verifies order and keeps paused playback paused',async()=>{
  const f=fixture({playing:false});await f.client.connect('10.77.0.93');await f.client.inventory();
  const result=await f.client.savePlaylist([first,second],10080,true,{playing:false,expectedPaths:[second,first]});
  assert.deepEqual(f.paths,[first,second]);assert.equal(result.verified,true);
  assert.deepEqual(f.config,{interval:10080,order:'random',sdcardMode:0});
});
test('an externally changed playlist blocks saving instead of overwriting it',async()=>{
  const f=fixture();await f.client.connect('10.77.0.93');await f.client.inventory();
  f.setPaths([first]);
  await assert.rejects(f.client.savePlaylist([second],30,false,{playing:true,expectedPaths:[second,first]}),/changed on the frame/);
  assert.ok(f.calls.every(c=>c.method==='GET'));
});
test('a paused frame can create its first playlist, while an unreadable active one is not guessed',async()=>{
  const f=fixture({playing:false,missingPlaylist:true});await f.client.connect('10.77.0.93');
  assert.equal((await f.client.playlist()).exists,false);
  await f.client.savePlaylist([first],30,false,{playing:false,expectedPaths:[]});
  assert.deepEqual(f.paths,[first]);assert.equal(f.config.sdcardMode,0);
  const active=fixture({missingPlaylist:true});await active.client.connect('10.77.0.93');
  await assert.rejects(active.client.playlist(),/HTTP 400/);
  assert.ok(active.calls.every(c=>c.method==='GET'));
});
test('move keeps binary/original/thumbnail together and updates the saved playlist',async()=>{
  const f=fixture();await f.client.connect('10.77.0.93');await f.client.inventory();
  const result=await f.client.move([first],'Family albums');
  const target=`photos/Family albums/bin/${a}_f13`;
  assert.equal(result.verified,true);assert.deepEqual(result.moved,[{from:first,to:target}]);
  assert.equal(result.playlistUpdated,true);assert.deepEqual(f.paths,[second,target]);
  assert.equal(f.config.sdcardMode,1);assert.equal(f.config.interval,720);
  for(const [kind,name,data] of [['bin',a+'_f13',panel],['original',a+'.jpg',jpeg],['thumb',a+'.jpg',jpeg]]) {
    assert.ok(!f.files.has(`photos/uncategorized/${kind}/${name}`));
    assert.deepEqual(f.files.get(`photos/Family albums/${kind}/${name}`),data);
  }
  const moves=f.calls.filter(c=>c.path==='/moveFile');assert.equal(moves.length,3);
  assert.equal(moves[0].headers.to,`photos/Family%20albums/bin/${a}_f13`);
  assert.equal(f.calls.filter(c=>c.method==='DELETE'||c.path==='/upload').length,0);
});
test('collisions, traversal and unknown photos are rejected before any move',async()=>{
  const f=fixture();await f.client.connect('10.77.0.93');await f.client.inventory();
  f.files.set(`photos/Portrait/original/${a}.jpg`,jpeg);
  await assert.rejects(f.client.move([first],'Portrait'),/already exists/);
  await assert.rejects(f.client.move([first],'../other'),/Invalid frame path/);
  await assert.rejects(f.client.move(['config.ini'],'Portrait'),/Choose files/);
  assert.ok(f.calls.every(c=>c.method==='GET'));assert.ok(f.files.has(first));
});
test('a partial move reports the verified new path and keeps the slideshow paused',async()=>{
  const f=fixture({failAsset:`photos/uncategorized/thumb/${a}.jpg`});
  await f.client.connect('10.77.0.93');await f.client.inventory();
  const result=await f.client.move([first],'Portrait');
  assert.equal(result.verified,false);assert.equal(result.moved.length,1);
  assert.deepEqual(f.paths,[second,`photos/Portrait/bin/${a}_f13`]);
  assert.equal(f.config.sdcardMode,0);assert.equal(f.files.size,4);
  assert.match(result.error,/Move incomplete/);
  assert.equal(f.calls.filter(c=>c.headers.from===`photos/uncategorized/thumb/${a}.jpg`&&c.method==='PUT').length,1);
});
test('moved verified copies survive omitted listings and helper reload',async()=>{
  const f=fixture({omit:true});await f.client.connect('10.77.0.93');await f.client.inventory();
  const result=await f.client.move([first],'Portrait');assert.equal(result.verified,true);
  const reloaded=new F13Client({request:f.request,cipher:f.client.cipher,savedCopies:f.catalog.at(-1)});
  await reloaded.connect('10.77.0.93');
  const listing=await reloaded.list('Portrait');
  assert.ok(listing.files.includes(`photos/Portrait/bin/${a}_f13`));
  assert.ok(!reloaded.savedCopies.some(c=>c.path===first));
});
test('standard JPEG companions are moved even when their listings omit them',async()=>{
  const f=fixture();
  const request=f.client.request;
  f.client.request=async(...args)=>args[2]==='/getFileList'&&/\/(original|thumb)$/.test(decodeURIComponent(args[3].dir))?Buffer.alloc(0):request(...args);
  await f.client.connect('10.77.0.93');await f.client.inventory();
  const result=await f.client.move([first],'Portrait');assert.equal(result.verified,true);
  assert.equal(f.calls.filter(c=>c.path==='/moveFile').length,3);
  assert.ok(f.files.has(`photos/Portrait/original/${a}.jpg`));
  assert.ok(f.files.has(`photos/Portrait/thumb/${a}.jpg`));
});
test('missing photos block playlist writes and bad read-back never starts playback',async()=>{
  const f=fixture({playing:false});await f.client.connect('10.77.0.93');await f.client.inventory();
  f.files.delete(first);
  await assert.rejects(f.client.savePlaylist([first],30,false,{playing:true,expectedPaths:[second,first]}),/Choose files/);
  assert.ok(f.calls.every(c=>c.method==='GET'));
  const g=fixture({playing:false});await g.client.connect('10.77.0.93');await g.client.inventory();
  const request=g.client.request;
  g.client.request=async(...args)=>args[2]==='/syncCarouselList'?Buffer.from('ignored'):request(...args);
  await assert.rejects(g.client.savePlaylist([first],30,false,{playing:true,expectedPaths:[second,first]}),/read-back differs/);
  assert.equal(g.calls.filter(c=>c.path==='/setCarouselConfig').length,0);
});
