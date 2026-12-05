import {networkInterfaces} from 'node:os';
import {F13Client, privateAddress} from './frame_protocol.mjs';

const numberOf = ip => ip.split('.').reduce((value, octet) => value * 256 + Number(octet), 0);
const addressOf = value => [24,16,8,0].map(shift => Math.floor(value / 2 ** shift) % 256).join('.');

// Only directly attached private IPv4 networks are eligible. Large networks
// are bounded to the computer's /24 neighborhood; discovery never walks an
// entire corporate /16, follows redirects, or sends a device write.
export function discoveryTargets(interfaces = networkInterfaces(), hint) {
  const entries = [];
  for (const [name, addresses] of Object.entries(interfaces)) {
    for (const entry of addresses ?? []) {
      if (entry.internal || !['IPv4',4].includes(entry.family)) continue;
      try { privateAddress(entry.address); } catch { continue; }
      const mask = String(entry.netmask ?? '').split('.');
      if (mask.length !== 4 || mask.some(p => !/^\d+$/.test(p) || Number(p)>255)) continue;
      const bits = numberOf(entry.netmask).toString(2).padStart(32,'0');
      if (!/^1*0*$/.test(bits)) continue;
      const prefix = bits.indexOf('0') < 0 ? 32 : bits.indexOf('0');
      if (prefix >= 31) continue;
      const scanPrefix = Math.max(prefix, 24);
      const block = 2 ** (32-scanPrefix);
      const start = Math.floor(numberOf(entry.address) / block) * block;
      entries.push({name, address:entry.address, prefix, scanPrefix, start, end:start+block-1,
        virtual:/virtual|vmware|vEthernet|docker|wsl|vpn|tunnel|tailscale|zerotier/i.test(name)});
    }
  }
  // Prefer physical Wi-Fi/Ethernet over virtual/VPN adapters when there are
  // more than four distinct networks. The scan is at most 1,017 addresses.
  entries.sort((a,b) => Number(a.virtual)-Number(b.virtual));
  const networks = [], ranges = new Set(), ownAddresses = new Set(entries.map(e=>e.address));
  let limited = false;
  for (const entry of entries) {
    if (ranges.has(entry.start)) continue;
    if (networks.length >= 4) { limited = true; continue; }
    ranges.add(entry.start); networks.push(entry);
    if (entry.prefix < 24) limited = true;
  }
  const eligible = ip => networks.some(n=>numberOf(ip)>n.start && numberOf(ip)<n.end);
  const targets = new Set();
  if (hint) {
    try { privateAddress(hint); if (eligible(hint) && !ownAddresses.has(hint)) targets.add(hint); } catch { /* An outdated/manual hint never expands the scan. */ }
  }
  // The documented direct-transfer address is a single, bounded fallback.
  if (!ownAddresses.has('192.168.51.1')) targets.add('192.168.51.1');
  for (const network of networks) {
    for (let value = network.start+1; value < network.end; value++) {
      const ip = addressOf(value);
      if (!ownAddresses.has(ip)) targets.add(ip);
    }
  }
  return {targets:[...targets], networks:networks.map(n=>`${addressOf(n.start)}/${n.scanPrefix}`), limited};
}

export async function discoverFrames(client, {interfaces, hint} = {}) {
  const plan = discoveryTargets(interfaces, hint);
  // Separate client state preserves the connected identity and known files.
  const reader = new F13Client({cipher:client.cipher, request:client.request});
  const devices = [];
  let next = 0, checked = 0;
  async function worker() {
    while (next < plan.targets.length) {
      const host = plan.targets[next++];
      try {
        devices.push(await reader.info(host, {timeout:800, deadline:1200, maxBytes:128*1024}));
      } catch { /* A closed port, unrelated HTTP server or sleeping device is not a match. */ }
      checked++;
    }
  }
  await Promise.all(Array.from({length:Math.min(32, plan.targets.length)}, worker));
  devices.sort((a,b)=>numberOf(a.host)-numberOf(b.host));
  return {devices, checked, networks:plan.networks, limited:plan.limited};
}
