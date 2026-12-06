import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {F13Client} from './frame_protocol.mjs';

const first='photos/Family photos/bin/first_f13';
const second='photos/Family photos/bin/second_f13';
const third='photos/Family photos/bin/third_f13';
const dir='photos/Family photos/bin';

function fixture({ignoreDeletes=false,failDelete=null,omitListing=false,failCache=false}={}) {
  const files=new Map([first,second,third].map(p=>[p,Buffer.alloc(960000,0x11)]));
  let cached=[...files.keys()];
  const writes=[];
  const client=new F13Client({request:async(host,method,url,headers={},body=Buffer.alloc(0))=>{
    const path=decodeURIComponent(headers.path??'');
    if(method!=='GET')writes.push({method,url,path:body.toString()});
    if(url==='/getDeviceInfo')return Buffer.from(JSON.stringify({deviceSn:'F13-DELETE-TEST',fwVersion:'2.2.8'}));
    if(url==='/getFileList') {
      const folder=decodeURIComponent(headers.dir);
      if(folder==='photos')return Buffer.from('dir:uncategorized\ndir:Family photos');
      if(folder===dir)return Buffer.from((omitListing?[]:cached).map(p=>'file:'+p.split('/').at(-1)).join('\n'));
      throw Error('Frame returned HTTP 400.');
    }
    if(url==='/getFile') {
      if(!files.has(path))throw Error('Frame returned HTTP 400.');
      return files.get(path);
    }
    if(url==='/deleteFile') {
      assert.equal(method,'DELETE');
      const selected=body.toString();
      assert.ok(!selected.includes('\n'),'firmware accepts exactly one path per request');
      if(selected===dir+'/filelist.bat') {
        if(failCache)throw Error('Cache invalidation timed out.');
        cached=[...files.keys()];
      } else {
        if(selected===failDelete)throw Error('Frame timed out. No automatic retry was made.');
        if(!ignoreDeletes)files.delete(selected);
      }
      return Buffer.from('ok');
    }
    throw Error('Unexpected request '+url);
  }});
  const open=async()=>{await client.connect('10.77.0.10');client.filesystem=true;await client.list('Family photos');};
  return {client,files,writes,open};
}

test('batch delete sends separate literal paths, invalidates the directory cache and verifies removal',async()=>{
  const f=fixture();await f.open();
  const result=await f.client.remove([first,second,first]);
  assert.equal(result.verified,true);assert.deepEqual(result.removed,[first,second]);
  assert.deepEqual(f.writes.map(w=>w.path),[first,second,dir+'/filelist.bat']);
  assert.deepEqual((await f.client.list('Family photos')).files,[third]);
  assert.ok(f.files.has(third));
});

test('HTTP success with unchanged files is reported as failure',async()=>{
  const f=fixture({ignoreDeletes:true});await f.open();
  await assert.rejects(f.client.remove([first,second]),/0\/2 photo removals verified.*still returns/);
  assert.equal(f.writes.filter(w=>w.path===first).length,1);
  assert.ok(f.client.known.has(first));
});

test('exact read prevents a false success when the folder listing omits an existing file',async()=>{
  const f=fixture({ignoreDeletes:true,omitListing:true});await f.open();f.client.known.add(first);
  await assert.rejects(f.client.remove([first]),/0\/1 photo removals verified/);
  assert.ok(f.files.has(first));
});

test('a write failure stops the batch, refreshes the cache and reports verified partial progress without retrying',async()=>{
  const f=fixture({failDelete:second});await f.open();
  await assert.rejects(f.client.remove([first,second,third]),/1\/3 photo removals verified.*timed out/);
  assert.deepEqual(f.writes.map(w=>w.path),[first,second,dir+'/filelist.bat']);
  assert.deepEqual((await f.client.list('Family photos')).files,[second,third]);
});

test('already-missing files in a stale cache can be removed from the refreshed gallery',async()=>{
  const f=fixture();await f.open();f.files.delete(first);
  await f.client.remove([first]);
  assert.deepEqual(f.writes.map(w=>w.path),[dir+'/filelist.bat']);
  assert.ok(!(await f.client.list('Family photos')).files.includes(first));
});

test('verified deletion removes remembered copies without changing other device catalogs',async()=>{
  const f=fixture();await f.open();
  const copy={device:f.client.deviceKey(),path:first,sha256:createHash('sha256').update(f.files.get(first)).digest('hex')};
  f.client.savedCopies=[copy,{...copy,device:'a'.repeat(64)}];
  let saved;f.client.onCopiesChanged=async copies=>{saved=[...copies];};
  await f.client.remove([first]);
  assert.deepEqual(saved,[{...copy,device:'a'.repeat(64)}]);
});

test('cache failure reports that files are gone but the gallery index remains stale',async()=>{
  const f=fixture({failCache:true});await f.open();
  await assert.rejects(f.client.remove([first]),/1\/1 photo removals verified.*Cache invalidation timed out/);
  assert.ok(!f.files.has(first));
});

test('unknown selections and invalid category paths never delete anything',async()=>{
  const f=fixture();await f.open();
  await assert.rejects(f.client.remove(['photos/Family photos/original/first.jpg']),/Choose files/);
  f.client.known.add('config.ini');
  await assert.rejects(f.client.remove(['config.ini']),/known photo category/);
  assert.deepEqual(f.writes,[]);
});
