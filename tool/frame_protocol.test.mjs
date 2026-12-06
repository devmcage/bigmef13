import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {createHash} from 'node:crypto';
import {F13Client, privateAddress, safePath, parseFiles, parseConfig, requestFrame} from './frame_protocol.mjs';
import {makeCipher} from './frame_cipher.mjs';
import {frameApi} from './frame_api.mjs';

const cipher=makeCipher(Buffer.alloc(32,7),Buffer.alloc(16,3));
function fixture() {
  const calls=[], files=new Set(['a_f13','b_f13']);let playlist='', config={interval:60,sdcardMode:0,order:'sequential'}, serial='F13-TEST';
  const client=new F13Client({cipher,request:async(host,method,path,headers={},body=Buffer.alloc(0))=>{
    calls.push({host,method,path,headers,body});
    if(path==='/getDeviceInfo')return Buffer.from(cipher.encrypt({deviceSn:serial,fwVersion:'TEST',userId:'PRIVATE-DO-NOT-RETURN'}));
    if(path==='/getFileList')return Buffer.from(headers.dir==='photos'?'dir:\noriginal\ncollection\nfile:\n':'dir:\nfile:\n'+[...files].join('\n'));
    if(path==='/preCheckUpload') {assert.equal(method,'PUT');assert.equal(headers.refreshNow,'false');return Buffer.from('ok');}
    if(path==='/upload') {assert.equal(method,'PUT');assert.equal(body.length,960000);assert.equal(headers.refreshNow,'false');assert.equal(headers.checkSum,'0');assert.equal(headers.dir,undefined);files.add(headers.md5);return Buffer.from('ok');}
    if(path==='/deleteFile') {assert.equal(method,'DELETE');assert.ok(!body.toString().includes('\n'));files.delete(body.toString().slice(1));return Buffer.from('ok');}
    if(path==='/syncCarouselList') {assert.equal(method,'PUT');playlist=body.toString();return Buffer.from('ok');}
    if(path==='/setCarouselConfig') {assert.equal(method,'PUT');config=JSON.parse(cipher.decrypt(body.toString()));return Buffer.from('ok');}
    if(path==='/getFile')return Buffer.from(headers.path==='playlist.bat'?playlist:JSON.stringify(config));
    throw Error('Unexpected request');
  }});
  return {client,calls,changeIdentity(){serial='F13-OTHER';}};
}
test('LAN targets and paths reject public hosts, rebinding names and traversal',()=>{
  for(const s of ['example.com','127.0.0.1','169.254.1.1','192.168.01.2','10.77.0.255','10.0.0.1:8080']) assert.throws(()=>privateAddress(s));
  assert.equal(privateAddress('192.168.51.1'),'192.168.51.1');
  for(const s of ['../foo','a/../b','foo\r\nHost:x','a//b','a\\b'])assert.throws(()=>safePath(s));
  assert.deepEqual(parseFiles('dir:\ncollection\nfile:\na_f13\n'),{dirs:['collection'],files:['a_f13']});
  assert.throws(()=>parseFiles('<html>Not a frame</html>'));
  assert.deepEqual(parseConfig('interval=10\norder=random\nsdcardMode=1'),{interval:10,order:'random',sdcardMode:1});
});
test('encrypted identity is sanitized and connect sends only GET',async()=>{
  const {client,calls}=fixture();const info=await client.connect('192.168.51.1');
  assert.equal(info.serial,'F13-TEST');assert.equal(info.userId,undefined);assert.deepEqual(calls.map(c=>[c.method,c.path]),[['GET','/getDeviceInfo']]);
});
test('2.2.8 physical category layout, per-line entries and encrypted configuration',async()=>{
  const calls=[];
  const client=new F13Client({cipher,request:async(host,method,path,headers={})=>{
    calls.push({method,path,headers});
    assert.equal(method,'GET'); // This compatibility probe never mutates a frame.
    if(path==='/getDeviceInfo')return Buffer.from(cipher.encrypt({deviceSn:'F13-TEST',fwVersion:'2.2.8'}));
    if(path==='/getFile')return Buffer.from(cipher.encrypt({interval:720,sdcardMode:1,order:'random'}));
    if(headers.dir==='' || headers.dir==='Family%20albums')throw Error('Frame returned HTTP 400.');
    if(headers.dir==='photos')return Buffer.from('dir:uncategorized\r\ndir:Portrait\r\ndir:Family albums\r\n');
    if(headers.dir==='photos/uncategorized/bin')return Buffer.alloc(0);
    if(headers.dir==='photos/Family%20albums/bin')return Buffer.from('file:'+ '0'.repeat(32)+'\r\nfile:test_f13\r\n');
    throw Error('Unexpected physical path');
  }});
  await client.connect('10.77.0.101');
  assert.deepEqual(await client.list('Family albums'),{files:['photos/Family albums/bin/test_f13'],dirs:[]});
  assert.deepEqual(await client.list(),{files:[],dirs:['Portrait','Family albums']});
  assert.deepEqual(await client.list('Family albums'),{files:['photos/Family albums/bin/test_f13'],dirs:[]});
  assert.deepEqual(await client.config(),{interval:720,sdcardMode:1,order:'random'});
  assert.ok(calls.every(c=>c.method==='GET'));
  assert.throws(()=>parseFiles('not a listing'));
});
test('upload/list/delete and playlist start/stop use read-back verification',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');
  const listing=await client.list();assert.deepEqual(listing.files,['/a_f13','/b_f13']);assert.deepEqual(listing.dirs,['collection']);
  const uploaded=await client.upload(Buffer.alloc(960000,0x11));assert.equal(uploaded.verified,true);
  const start=await client.slideshow(['/b_f13','/a_f13'],15,true);assert.equal(start.config.sdcardMode,1);
  const stop=await client.stop();assert.equal(stop.config.sdcardMode,0);
  await client.remove(['/a_f13']);assert.ok(!(await client.list()).files.includes('/a_f13'));
  assert.equal(calls.find(c=>c.path==='/syncCarouselList').body.toString(),'/b_f13\n/a_f13');
  assert.ok(calls.every(c=>!c.path.includes('bind')&&!c.path.includes('sendCommand')));
});

test('slideshow periods through one week are saved and read back, with invalid intervals blocked',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');await client.list();
  for(const interval of [30,720,1440,10080]) {
    const result=await client.slideshow(['/a_f13'],interval,false);
    assert.equal(result.config.interval,interval);assert.equal(result.verified,true);
  }
  const writes=calls.filter(c=>c.method!=='GET').length;
  for(const interval of [0,10081,1.5,NaN])await assert.rejects(client.slideshow(['/a_f13'],interval,false),/1-10080/);
  assert.equal(calls.filter(c=>c.method!=='GET').length,writes);
});
test('unknown files, invalid packed data and changed identity never write',async()=>{
  const {client,calls,changeIdentity}=fixture();await client.connect('192.168.51.1');await client.list();
  await assert.rejects(client.remove(['/config.ini']));await assert.rejects(client.upload(Buffer.alloc(960000,0x44)));
  changeIdentity();await assert.rejects(client.remove(['/a_f13']),/identity changed/);
  assert.ok(calls.every(c=>c.method==='GET'));
});
test('an acknowledged but unchanged upload is reported as unverified, never retried',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');const request=client.request;
  client.request=async(...args)=>args[2]==='/upload'?(calls.push({path:'/upload',method:'PUT'}),Buffer.from('ok')):request(...args);
  await assert.rejects(client.upload(Buffer.alloc(960000,0x11)),/not found on read-back/);
  assert.equal(calls.filter(c=>c.path==='/upload').length,1);
});
test('real HTTP request sends protocol headers/body and does not follow redirects',async t=>{
  const server=http.createServer(async(req,res)=>{
    if(req.url==='/redirect'){res.writeHead(302,{Location:'/unexpected'});res.end();return;}
    assert.equal(req.method,'PUT');assert.equal(req.url,'/upload');assert.equal(req.headers.md5,'test_f13');assert.equal(req.headers.connection,'close');assert.equal(req.headers['content-length'],'4');
    const chunks=[];for await(const chunk of req)chunks.push(chunk);assert.equal(Buffer.concat(chunks).toString(),'data');res.end('ack');
  });
  await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>server.close());const options={port:server.address().port};
  assert.equal((await requestFrame('127.0.0.1','PUT','/upload',{md5:'test_f13'},Buffer.from('data'),options)).toString(),'ack');
  await assert.rejects(requestFrame('127.0.0.1','GET','/redirect',{},Buffer.alloc(0),options),/HTTP 302/);
});

test('vendor-sized streaming preserves the complete panel payload and Content-Length framing',async t=>{
  const expected=Buffer.alloc(960000);for(let i=0;i<expected.length;i++)expected[i]=i%251;
  const server=http.createServer(async(req,res)=>{
    assert.equal(req.method,'PUT');assert.equal(req.url,'/upload');
    assert.equal(req.headers['content-length'],String(expected.length));
    assert.equal(req.headers['transfer-encoding'],undefined);assert.equal(req.headers['content-type'],undefined);
    const chunks=[];for await(const chunk of req)chunks.push(chunk);
    assert.deepEqual(Buffer.concat(chunks),expected);res.end('upload OK');
  });
  await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>server.close());
  const ack=await requestFrame('127.0.0.1','PUT','/upload',{md5:'test_f13',refreshNow:'false'},expected,{port:server.address().port});
  assert.equal(ack.toString(),'upload OK');
});
test('local HTTP bridge refuses foreign origins, missing tokens and unconfirmed writes',async t=>{
  const client=fixture().client;
  const server=http.createServer();await new Promise(r=>server.listen(0,'127.0.0.1',r));
  t.after(()=>server.close());const port=server.address().port,api=frameApi(client,{port});server.on('request',(req,res)=>{void api(req,res);});
  const base=`http://127.0.0.1:${port}/api/frame/`;
  let response=await fetch(base+'status',{headers:{Origin:'https://unrelated.example'}});assert.equal(response.status,400);
  response=await fetch(base+'status');const status=await response.json();assert.equal(status.device,null);assert.equal(status.cipherReady,true);
  response=await fetch(base+'connect',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({host:'192.168.51.1'})});assert.equal(response.status,400);
  const headers={'Content-Type':'application/json','X-Bigme-Token':status.token};
  response=await fetch(base+'connect',{method:'POST',headers,body:JSON.stringify({host:'192.168.51.1'})});assert.equal(response.status,200);assert.equal((await response.json()).result.serial,'F13-TEST');
  response=await fetch(base+'stop',{method:'POST',headers,body:'{}'});assert.equal(response.status,400);
  for(const operation of ['move','save-playlist']) {
    response=await fetch(base+operation,{method:'POST',headers,body:'{}'});assert.equal(response.status,400);
    assert.match((await response.json()).error,/confirmation required/);
  }
});

test('photo reader uses matching thumbnails and originals, then validated panel fallback',async()=>{
  const {client,calls}=fixture(); await client.connect('192.168.51.1'); await client.list();
  const request=client.request;
  client.request=async(host,method,path,headers={},body)=>{
    calls.push({method,path,headers});
    if(path==='/getFileList' && headers.dir.endsWith('/thumb'))return Buffer.from('file:a_thumb.jpg');
    if(path==='/getFileList' && headers.dir.endsWith('/original'))return Buffer.from('file:a.jpg');
    if(path==='/getFile')return headers.path.endsWith('.jpg')?Buffer.from([255,216,255,217]):Buffer.alloc(960000,0x11);
    return request(host,method,path,headers,body);
  };
  const thumb=await client.image('/a_f13',true);assert.equal(thumb.source,'thumb');assert.equal(thumb.format,'image');
  const full=await client.image('/a_f13');assert.equal(full.source,'original');
  const packed=await client.image('/b_f13');assert.equal(packed.source,'panel');assert.equal(Buffer.from(packed.bytes,'base64').length,960000);
  await assert.rejects(client.image('config.ini'),/Choose files/);
  assert.ok(calls.every(c=>c.method==='GET'));
  client.request=async(host,method,path,headers={},body)=>path==='/getFile'?Buffer.from([0]):path==='/getFileList'?Buffer.alloc(0):request(host,method,path,headers,body);
  await assert.rejects(client.image('/a_f13'),/did not return a readable photo/);
});

test('saving repeated processed copies gives distinct names and preserves all originals',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');await client.list();
  const first=await client.upload(Buffer.alloc(960000,0x11),{copy:true,processed:true});
  const second=await client.upload(Buffer.alloc(960000,0x11),{copy:true,processed:true});
  assert.notEqual(first.name,second.name);assert.match(first.name,/^[a-f0-9]{32}_f13$/);assert.equal(first.processed,true);
  const listing=await client.list();assert.ok(listing.files.includes('/a_f13'));assert.ok(listing.files.includes('/b_f13'));
  assert.ok(listing.files.includes(first.path));assert.ok(listing.files.includes(second.path));
  assert.equal(calls.filter(c=>c.method==='DELETE').length,0);
  assert.ok(calls.filter(c=>c.path==='/upload').every(c=>c.headers.refreshNow==='false'));
});

test('static mode stops playback and requests refresh only for an enumerated file',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');await client.list();
  const request=client.request;
  client.request=async(...args)=>{
    if(args[2]==='/preCheckUpload'){calls.push({method:args[1],path:args[2],headers:args[3]});return Buffer.from('file exist');}
    return request(...args);
  };
  const result=await client.staticImage('/a_f13');assert.equal(result.config.sdcardMode,0);
  const refresh=calls.find(c=>c.path==='/preCheckUpload');assert.equal(refresh.headers.md5,'a_f13');assert.equal(refresh.headers.refreshNow,'true');
  assert.equal(calls.filter(c=>c.path==='/upload').length,0);
  await assert.rejects(client.staticImage('/unknown'),/Choose files/);
  client.request=async(...args)=>args[2]==='/preCheckUpload'?Buffer.from('ok'):request(...args);
  await assert.rejects(client.staticImage('/a_f13'),/Slideshow stopped/);
});

test('pause preserves interval and order when firmware replaces the whole configuration',async()=>{
  const {client,calls}=fixture();await client.connect('192.168.51.1');await client.list();
  await client.slideshow(['/a_f13'],720,true);
  const stopped=await client.stop();assert.deepEqual(stopped.config,{interval:720,sdcardMode:0,order:'random'});
  const write=calls.filter(c=>c.path==='/setCarouselConfig').at(-1);
  assert.deepEqual(JSON.parse(cipher.decrypt(write.body.toString())),{interval:720,sdcardMode:0,order:'random'});
});

test('paused incomplete settings stay explicitly unknown, while invalid active settings fail',()=>{
  assert.deepEqual(parseConfig('{"sdcardMode":0}'),{interval:null,sdcardMode:0,order:null});
  assert.deepEqual(parseConfig('interval=0\nsdcardMode=0\norder='),{interval:null,sdcardMode:0,order:null});
  assert.deepEqual(parseConfig('\uFEFF; comment\r\n[carousel]\r\nINTERVAL = 720\r\nSDCARDMODE = 0\r\nORDER = Random\0'),{interval:720,sdcardMode:0,order:'random'});
  for(const text of ['{"sdcardMode":1}', '{"sdcardMode":1,"interval":0,"order":"random"}',
    '{"sdcardMode":null}', '{"sdcardMode":false}', '{"sdcardMode":0,"interval":-1,"order":"random"}',
    '{"sdcardMode":0,"interval":720,"order":"other"}', 'null', '[]', '<html>error</html>'])assert.throws(()=>parseConfig(text),/Unrecognized/);
});

test('pause accepts an already-paused partial config without rewriting preferences',async()=>{
  const {client,calls}=fixture();const request=client.request;
  client.request=async(...args)=>args[2]==='/getFile'?Buffer.from(cipher.encrypt({sdcardMode:0})):request(...args);
  await client.connect('192.168.51.1');
  const result=await client.stop();assert.equal(result.verified,true);
  assert.deepEqual(result.config,{interval:null,sdcardMode:0,order:null});
  assert.ok(calls.every(c=>c.method==='GET'));
});

test('an unreadable current config blocks the write, and unreadable read-back reports uncertainty',async()=>{
  {
    const {client,calls}=fixture();const request=client.request;
    client.request=async(...args)=>args[2]==='/getFile'?Buffer.from('{"sdcardMode":1}'):request(...args);
    await client.connect('192.168.51.1');await assert.rejects(client.stop(),/No settings were sent/);
    assert.ok(calls.every(c=>c.method==='GET'));
  }
  {
    const {client,calls}=fixture();await client.connect('192.168.51.1');await client.list();await client.slideshow(['/a_f13'],720,true);
    const request=client.request;let wrote=false;
    client.request=async(...args)=>{
      if(args[2]==='/setCarouselConfig')wrote=true;
      if(args[2]==='/getFile' && wrote)return Buffer.from('<html>error</html>');
      return request(...args);
    };
    await assert.rejects(client.stop(),/pause command was sent.*could not be verified/);
    assert.equal(calls.filter(c=>c.path==='/setCarouselConfig').length,2);
  }
});

test('explicit slideshow settings recover from missing paused interval and order',async()=>{
  const {client}=fixture();const request=client.request;let wrote=false;
  client.request=async(...args)=>{
    if(args[2]==='/setCarouselConfig')wrote=true;
    if(args[2]==='/getFile' && args[3]?.path==='config.ini' && !wrote)return Buffer.from(cipher.encrypt({sdcardMode:0}));
    return request(...args);
  };
  await client.connect('192.168.51.1');await client.list();
  const result=await client.slideshow(['/a_f13'],30,false);
  assert.deepEqual(result.config,{interval:30,sdcardMode:1,order:'sequential'});
});

test('HTTP 200 empty virtual paths still detect physical storage before uploading',async()=>{
  const calls=[], names=new Set(['original_f13']);
  const client=new F13Client({request:async(host,method,path,headers={},body=Buffer.alloc(0))=>{
    calls.push({method,path,headers});
    if(path==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:'F13-TEST',fwVersion:'2.2.8'}));
    if(path==='/getFileList') {
      if(headers.dir==='photos')return Buffer.from('dir:uncategorized\ndir:Portrait\ndir:Landscape');
      if(headers.dir==='photos/uncategorized')return Buffer.from('dir:original\ndir:thumb\ndir:bin');
      if(headers.dir==='photos/uncategorized/bin')return Buffer.from([...names].map(n=>'file:'+n).join('\n'));
      if(headers.dir==='photos/Portrait/bin')return Buffer.from('file:portrait_f13');
      return Buffer.alloc(0);
    }
    if(path==='/preCheckUpload'){assert.equal(headers.dir,'photos/uncategorized/bin');return Buffer.from('ok');}
    if(path==='/upload'){assert.equal(headers.dir,'photos/uncategorized/bin');assert.equal(body.length,960000);names.add(headers.md5);return Buffer.from('ok');}
    throw Error('Unexpected request');
  }});
  await client.connect('10.77.0.93');
  const root=await client.list();assert.equal(client.filesystem,true);
  assert.deepEqual(root.files,['photos/uncategorized/bin/original_f13']);
  assert.deepEqual((await client.list('Portrait')).files,['photos/Portrait/bin/portrait_f13']);
  const uploaded=await client.upload(Buffer.alloc(960000,0x11),{copy:true,processed:true});
  assert.equal(uploaded.verified,true);assert.ok(uploaded.path.startsWith('photos/uncategorized/bin/'));
  assert.ok(calls.every(c=>c.method!=='DELETE'));
});

test('a NUL upload-preparation response never counts as permission to send pixels',async()=>{
  const {client,calls}=fixture();const request=client.request;
  client.request=async(...args)=>args[2]==='/preCheckUpload'?Buffer.from([0]):request(...args);
  await client.connect('192.168.51.1');
  await assert.rejects(client.upload(Buffer.alloc(960000,0x11)),/No payload was sent/);
  assert.equal(calls.filter(c=>c.path==='/upload').length,0);
});

test('vendor bundle uploads JPEG companions then actual panel bytes with canonical identity',async()=>{
  const calls=[], stored=new Map();let trace;
  const client=new F13Client({onUploadTrace:t=>{trace=t;},request:async(host,method,path,headers={},body=Buffer.alloc(0))=>{
    calls.push({method,path,headers,body});
    if(path==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:'F13-TEST',fwVersion:'2.2.8'}));
    if(path==='/getFileList') {
      if(headers.dir==='photos')return Buffer.from('dir:uncategorized');
      if(headers.dir==='photos/uncategorized')return Buffer.from('dir:bin\ndir:original\ndir:thumb');
      return Buffer.from([...stored.keys()].filter(k=>k.slice(0,k.lastIndexOf('/'))===headers.dir).map(k=>'file:'+k.slice(k.lastIndexOf('/')+1)).join('\n'));
    }
    if(path==='/preCheckUpload')return Buffer.from('ok');
    if(path==='/upload') {
      assert.equal(headers.refreshNow,'false');assert.equal(headers.checkSum,String(body.reduce((a,b)=>(a+b)&255,0)));
      stored.set(headers.dir+'/'+headers.md5,body);return Buffer.from('ok');
    }
    throw Error('Unexpected request');
  }});
  await client.connect('10.77.0.93');
  const jpeg=Buffer.from([255,216,255,217]), panel=Buffer.alloc(960000,0x11);
  const uploaded=await client.upload(panel,{copy:true,processed:true,original:jpeg,thumbnail:jpeg});
  const writes=calls.filter(c=>c.path==='/upload');
  assert.deepEqual(writes.map(c=>c.headers.dir),['photos/uncategorized/original','photos/uncategorized/thumb','photos/uncategorized/bin']);
  const stem=createHash('md5').update(writes[0].body).digest('hex');
  assert.equal(writes[0].headers.md5,stem+'.jpg');assert.equal(writes[1].headers.md5,stem+'.jpg');assert.equal(writes[2].headers.md5,stem+'_f13');
  assert.deepEqual(writes[2].body,panel);assert.equal(uploaded.path,'photos/uncategorized/bin/'+stem+'_f13');
  assert.equal(trace.verified,true);assert.equal(trace.assets.length,3);assert.equal(JSON.stringify(trace).includes(panel.toString('base64')),false);
  await assert.rejects(client.upload(panel,{original:jpeg}),/both a valid JPEG/);
});

test('failed bundle records responses without retrying or sending later assets',async()=>{
  const {client,calls}=fixture();let trace;client.onUploadTrace=t=>{trace=t;};
  const request=client.request;client.request=async(...args)=>args[2]==='/preCheckUpload'?Buffer.from('error: no storage'):request(...args);
  await client.connect('192.168.51.1');
  await assert.rejects(client.upload(Buffer.alloc(960000,0x11),{original:Buffer.from([255,216,255,217]),thumbnail:Buffer.from([255,216,255,217])}),/refused upload/);
  assert.equal(trace.assets.length,1);assert.equal(trace.assets[0].precheck,'error: no storage');assert.equal(calls.filter(c=>c.path==='/upload').length,0);
});

test('missing listings trigger exact-file and nonexistent-path checks without another upload',async()=>{
  const {client,calls}=fixture();const request=client.request;let trace;client.onUploadTrace=t=>{trace=t;};
  const panel=Buffer.alloc(960000,0x11);
  client.request=async(...args)=>{
    if(args[2]==='/upload'){calls.push({path:'/upload',method:'PUT'});return Buffer.from('upload OK');}
    if(args[2]==='/getFile')return args[3].path.includes('studio_missing_')?Buffer.from([0]):panel;
    return request(...args);
  };
  await client.connect('192.168.51.1');
  await assert.rejects(client.upload(panel,{copy:true}),/Exact file checks: 1\/1/);
  assert.equal(trace.fileChecks[0].exact,true);assert.equal(trace.fileChecks[0].receivedBytes,960000);
  assert.equal(trace.missingControl.matchesPanel,false);assert.equal(trace.missingControl.receivedBytes,1);
  assert.equal(trace.transport,'vendor-stream-6144');assert.equal(trace.verified,undefined);
  assert.equal(calls.filter(c=>c.path==='/upload').length,1);
});

test('exact files plus a rejected missing path verify a copy even when the frame omits it from listings',async()=>{
  const stored=new Map(),writes=[];let serial='F13-TEST',saved=[];
  const request=async(host,method,path,headers={},body=Buffer.alloc(0))=>{
    if(path==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:serial,fwVersion:'2.2.8'}));
    if(path==='/getFileList') {
      if(headers.dir==='photos')return Buffer.from('dir:uncategorized\ndir:Portrait');
      if(headers.dir==='photos/uncategorized')return Buffer.from('dir:bin\ndir:original\ndir:thumb');
      return Buffer.alloc(0); // Actual firmware omits newly uploaded files.
    }
    if(path==='/preCheckUpload')return Buffer.from('200 continue send');
    if(path==='/upload'){writes.push(headers.md5);stored.set(headers.dir+'/'+headers.md5,Buffer.from(body));return Buffer.from('upload OK');}
    if(path==='/getFile') {if(stored.has(headers.path))return stored.get(headers.path);throw Error('Frame returned HTTP 400.');}
    throw Error('Unexpected request');
  };
  let trace;
  const client=new F13Client({request,onUploadTrace:t=>{trace=t;},onCopiesChanged:c=>{saved=structuredClone(c);}});
  await client.connect('10.77.0.93');
  const jpeg=Buffer.from([255,216,255,217]);
  const result=await client.upload(Buffer.alloc(960000,0x11),{copy:true,processed:true,original:jpeg,thumbnail:jpeg});
  assert.equal(result.verified,true);assert.equal(result.listed,false);assert.equal(result.verification,'exact-files');
  assert.equal(trace.fileChecks.every(c=>c.exact),true);assert.equal(trace.verified,true);
  assert.deepEqual((await client.list()).files,[result.path]);client.assertFiles([result.path]);
  assert.equal((await client.image(result.path,true)).source,'thumb');
  assert.equal((await client.image(result.path,false)).source,'original');
  assert.equal(writes.length,3);assert.equal(saved.length,1);
  const reopened=new F13Client({request,savedCopies:saved});await reopened.connect('10.77.0.93');
  assert.deepEqual((await reopened.list()).files,[result.path]);
  serial='F13-OTHER';await reopened.connect('10.77.0.93');assert.deepEqual((await reopened.list()).files,[]);
  serial='F13-TEST';await client.connect('10.77.0.93');
  stored.delete(result.path);assert.deepEqual((await client.list()).files,[]);assert.equal(saved.length,0);
  assert.equal(writes.length,3); // Reconnects and refreshes never re-upload.
});
