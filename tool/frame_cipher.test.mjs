import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile, mkdtemp, copyFile, writeFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import net from 'node:net';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createFrameCipher} from './frame_cipher.mjs';
import {F13Client} from './frame_protocol.mjs';
import {discoverFrames} from './frame_discovery.mjs';

// Known wire responses with synthetic identity/settings, captured independently
// of the standalone implementation. No physical device or account data.
const fixtures = JSON.parse(await readFile(new URL('./frame_cipher.fixture.json', import.meta.url), 'utf8'));

test('built-in F13 decoder matches known identity and playback wire responses', () => {
  const cipher = createFrameCipher();
  for (const {encrypted, decoded} of Object.values(fixtures)) {
    assert.deepEqual(JSON.parse(cipher.decrypt(encrypted)), decoded);
    assert.equal(cipher.encrypt(decoded), encrypted);
  }
});

test('default client identifies encrypted frames and reads encrypted settings without setup', async () => {
  const calls = [];
  const client = new F13Client({request:async (host, method, path, headers) => {
    calls.push({host, method, path, headers});
    if (path === '/getDeviceInfo') return Buffer.from(fixtures.identity.encrypted);
    if (path === '/getFile' && headers.path === 'config.ini') return Buffer.from(fixtures.config.encrypted);
    throw Error('Unexpected request');
  }});
  const info = await client.connect('192.168.7.11');
  assert.equal(info.serial, fixtures.identity.decoded.deviceSn);
  assert.deepEqual(await client.config(), fixtures.config.decoded);
  assert.ok(calls.every(call => call.method === 'GET'));
});

test('Find my frame recognizes known encrypted identities with the default decoder', async () => {
  const client = new F13Client({request:async (host, method, path) => {
    assert.equal(method, 'GET');
    assert.equal(path, '/getDeviceInfo');
    if (host === '192.168.7.11') return Buffer.from(fixtures.identity.encrypted);
    throw Error('Connection refused');
  }});
  const result = await discoverFrames(client, {interfaces:{WiFi:[{
    family:'IPv4', address:'192.168.7.10', netmask:'255.255.255.248', internal:false,
  }]}});
  assert.deepEqual(result.devices.map(device => device.host), ['192.168.7.11']);
  assert.equal(result.devices[0].serial, fixtures.identity.decoded.deviceSn);
  assert.equal(client.device, null);
});

test('standalone helper starts with only its JavaScript modules and web files', {timeout:10000}, async t => {
  const root = await mkdtemp(path.join(tmpdir(), 'bigme-helper-'));
  let child;
  t.after(async () => {
    if (child?.pid && child.exitCode === null && child.signalCode === null) {
      const closed = once(child, 'close');
      child.kill();
      await closed;
    }
    await rm(root, {recursive:true, force:true});
  });
  for (const name of ['serve.mjs', 'frame_api.mjs', 'frame_protocol.mjs', 'frame_discovery.mjs', 'frame_cipher.mjs']) {
    await copyFile(new URL(name, import.meta.url), path.join(root, name));
  }
  await writeFile(path.join(root, 'index.html'), '<title>Standalone frame helper</title>');
  const reservation = net.createServer();
  await new Promise(resolve => reservation.listen(0, '127.0.0.1', resolve));
  const port = reservation.address().port;
  await new Promise(resolve => reservation.close(resolve));
  child = spawn(process.execPath, [path.join(root, 'serve.mjs')], {
    cwd:root, env:{...process.env, BIGME_PORT:String(port)}, windowsHide:true,
    stdio:['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  child.stderr.on('data', chunk => {output += chunk;});
  await new Promise((resolve, reject) => {
    child.on('error', reject);
    child.on('exit', code => reject(Error(`Helper exited ${code}: ${output}`)));
    child.stdout.on('data', chunk => {
      output += chunk;
      if (output.includes('Frame bridge ready.')) resolve();
    });
  });
  const base = `http://127.0.0.1:${port}/`;
  const status = await (await fetch(base+'api/frame/status')).json();
  assert.equal(status.cipherReady, true);
  assert.equal(status.device, null);
  assert.match(await (await fetch(base)).text(), /Standalone frame helper/);
});
