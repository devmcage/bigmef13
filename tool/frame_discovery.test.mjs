import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {discoveryTargets, discoverFrames} from './frame_discovery.mjs';
import {F13Client, requestFrame} from './frame_protocol.mjs';
import {makeCipher} from './frame_cipher.mjs';
import {frameApi} from './frame_api.mjs';

const nic = (address, netmask='255.255.255.0', internal=false) => ({family:'IPv4',address,netmask,internal});

test('discovery stays on attached private networks, prioritizes hints and excludes this computer', () => {
  const plan=discoveryTargets({WiFi:[nic('192.168.7.10','255.255.255.248')],Loopback:[nic('127.0.0.1',undefined,true)],Public:[nic('8.8.8.8')],IPv6:[{family:'IPv6',address:'::1',internal:false}]},'192.168.7.12');
  assert.equal(plan.targets[0],'192.168.7.12');
  assert.deepEqual(new Set(plan.targets),new Set(['192.168.51.1','192.168.7.9','192.168.7.11','192.168.7.12','192.168.7.13','192.168.7.14']));
  assert.deepEqual(plan.networks,['192.168.7.8/29']);assert.equal(plan.limited,false);
  assert.ok(!discoveryTargets({WiFi:[nic('192.168.7.10')]},'10.4.5.6').targets.includes('10.4.5.6'));
  assert.deepEqual(discoveryTargets({Bad:[nic('192.168.7.10','255.0.255.0')]},'example.com').targets,['192.168.51.1']);
});

test('large and duplicate networks are bounded, with physical adapters ahead of virtual ones', () => {
  const plan=discoveryTargets({VPN:[nic('10.1.1.5','255.0.0.0')],WiFi:[nic('192.168.7.10','255.255.0.0')],Ethernet:[nic('192.168.7.11')],LAN2:[nic('192.168.8.10')],LAN3:[nic('192.168.9.10')],LAN4:[nic('192.168.10.10')]});
  assert.equal(plan.limited,true);assert.equal(plan.networks.length,4);assert.ok(plan.targets.length<=1017);
  assert.ok(!plan.targets.some(ip=>ip.startsWith('10.')));
  assert.equal(plan.networks.filter(n=>n.startsWith('192.168.7.')).length,1);
});

test('scan recognizes plain/encrypted F13 identities, ignores unrelated devices and preserves connection state', async () => {
  const cipher=makeCipher(Buffer.alloc(32,7),Buffer.alloc(16,3)), calls=[];
  let active=0, maximum=0;
  const client=new F13Client({cipher,request:async(host,method,path,headers,body,options)=>{
    calls.push({host,method,path});assert.equal(method,'GET');assert.equal(path,'/getDeviceInfo');
    assert.ok(options.deadline<=1500);assert.ok(options.maxBytes<=128*1024);
    active++;maximum=Math.max(maximum,active);await new Promise(r=>setTimeout(r,5));active--;
    const identity={deviceSn:'F13-TEST-'+host,fwVersion:'TEST',userId:'PRIVATE'};
    if(host==='192.168.7.11')return Buffer.from(JSON.stringify(identity));
    if(host==='192.168.7.12')return Buffer.from(cipher.encrypt(identity));
    if(host==='192.168.7.13')return Buffer.from(JSON.stringify({...identity,deviceSn:'F7-OTHER'}));
    if(host==='192.168.7.14')return Buffer.from('<html>Unrelated server</html>');
    throw Error('Connection refused');
  }});
  client.device={serial:'F13-EXISTING'};client.host='192.168.7.11';client.known.add('/existing');
  const result=await discoverFrames(client,{interfaces:{WiFi:[nic('192.168.7.10','255.255.255.248')]}});
  assert.deepEqual(result.devices.map(d=>d.host),['192.168.7.11','192.168.7.12']);
  assert.equal(result.checked,6);assert.equal(calls.length,6);assert.ok(maximum>1 && maximum<=32);
  assert.ok(result.devices.every(d=>d.userId===undefined));assert.equal(client.device.serial,'F13-EXISTING');assert.ok(client.known.has('/existing'));
});

test('discovery response limits and absolute deadlines stop oversized and slow devices', async t => {
  const server=http.createServer((req,res)=>{
    if(req.url==='/large'){res.end(Buffer.alloc(200));return;}
    res.write('.');const interval=setInterval(()=>res.write('.'),10);res.on('close',()=>clearInterval(interval));
  });
  await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>server.close());const port=server.address().port;
  await assert.rejects(requestFrame('127.0.0.1','GET','/large',{},Buffer.alloc(0),{port,maxBytes:64,deadline:1000}),/too large/);
  await assert.rejects(requestFrame('127.0.0.1','GET','/slow',{},Buffer.alloc(0),{port,timeout:1000,deadline:100}),/discovery timed out/);
});

test('discovery API requires the local token/origin and never scans on status requests', async t => {
  let scans=0;
  const server=http.createServer();await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>server.close());
  const port=server.address().port;
  const api=frameApi(new F13Client(),{port,discover:async(client,{hint})=>{scans++;assert.equal(hint,'192.168.7.11');return {devices:[],checked:6,networks:['192.168.7.8/29'],limited:false};}});
  server.on('request',(req,res)=>{void api(req,res);});
  const base=`http://127.0.0.1:${port}/api/frame/`;
  const status=await (await fetch(base+'status')).json();assert.equal(scans,0);
  let response=await fetch(base+'discover',{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});assert.equal(response.status,400);assert.equal(scans,0);
  const headers={'Content-Type':'application/json','X-Bigme-Token':status.token};
  response=await fetch(base+'discover',{method:'POST',headers:{...headers,Origin:'https://unrelated.example'},body:'{}'});assert.equal(response.status,400);assert.equal(scans,0);
  response=await fetch(base+'discover',{method:'POST',headers,body:JSON.stringify({hint:'192.168.7.11'})});assert.equal(response.status,200);assert.equal(scans,1);assert.equal((await response.json()).result.checked,6);
});
