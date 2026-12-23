#!/usr/bin/env node
// Builds Assets/address-owners.bin, the list that tells the Network page which company runs an address.
// Source: IP to ASN Lite by DB-IP (https://db-ip.com), CC BY 4.0. The credit is in THIRD_PARTY_NOTICES.md and on the page.
//
//   node build-address-owners.mjs                         the list of this month
//   node build-address-owners.mjs dbip-asn-lite-….csv.gz   a file that is already here
//
// The file, all numbers little-endian:
//   "CSAO" · version 1 · year × 100 + month · count of names · count of IPv4 rows · count of IPv6 rows · bytes of names · 0   (8 × UInt32)
//   IPv6 starts, the first 64 bits (UInt64) · IPv4 starts (UInt32) · IPv4 name (UInt32) · IPv6 name (UInt32)
//   name offsets (UInt32, one more than the count) · names (UTF-8)
// A row holds from its start to the start of the next row. Name 0 is "no owner".

import { readFileSync, writeFileSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const out = join(dirname(fileURLToPath(import.meta.url)), 'Assets', 'address-owners.bin');
const now = new Date();
let month = `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, '0')}`;
let raw;
if (process.argv[2]) {
  raw = readFileSync(process.argv[2]);
  month = /(\d{4}-\d{2})/.exec(process.argv[2])?.[1] ?? month;
} else {
  const url = `https://download.db-ip.com/free/dbip-asn-lite-${month}.csv.gz`;
  const answer = await fetch(url);
  if (!answer.ok) throw new Error(`${url} answered ${answer.status}`);
  raw = Buffer.from(await answer.arrayBuffer());
}
const text = (raw[0] === 0x1f ? gunzipSync(raw) : raw).toString('utf8');

// The names people know. The rest loses only its legal form.
const known = [
  [/^google\b/i, 'Google'], [/^youtube\b/i, 'YouTube'], [/^amazon\b/i, 'Amazon'], [/^apple inc/i, 'Apple'], [/^microsoft\b/i, 'Microsoft'],
  [/^(facebook|meta platforms|instagram)\b/i, 'Meta'], [/^whatsapp\b/i, 'WhatsApp'], [/^cloudflare\b/i, 'Cloudflare'], [/^akamai\b/i, 'Akamai'], [/^linode\b/i, 'Akamai'],
  [/^fastly\b/i, 'Fastly'], [/^github\b/i, 'GitHub'], [/^twitter\b/i, 'X'], [/^x corp/i, 'X'], [/^hetzner\b/i, 'Hetzner'], [/^ovh\b/i, 'OVH'], [/^digitalocean\b/i, 'DigitalOcean'],
  [/^oracle\b/i, 'Oracle'], [/^telegram\b/i, 'Telegram'], [/^netflix\b/i, 'Netflix'], [/^valve\b/i, 'Valve (Steam)'], [/^spotify\b/i, 'Spotify'], [/^dropbox\b/i, 'Dropbox'],
  [/^openai\b/i, 'OpenAI'], [/^anthropic\b/i, 'Anthropic'], [/^automattic\b/i, 'Automattic (WordPress)'], [/^datacamp limited/i, 'Datacamp (CDN77)'], [/^alibaba\b/i, 'Alibaba'],
  [/^tencent\b/i, 'Tencent'], [/^bytedance\b/i, 'ByteDance (TikTok)'], [/^the constant company/i, 'Vultr'], [/^level 3\b/i, 'Lumen'], [/^salesforce\b/i, 'Salesforce'],
  [/^zoom video/i, 'Zoom'], [/^slack\b/i, 'Slack'], [/^discord\b/i, 'Discord'], [/^tailscale\b/i, 'Tailscale'], [/^vercel\b/i, 'Vercel'], [/^stripe\b/i, 'Stripe'],
];
const legal = /[\s,]+(inc|llc|l\.l\.c|ltd|limited|corp|corporation|co|company|gmbh|ag|s\.?a|s\.?a\.?s|sarl|s\.?r\.?l|s\.?p\.?a|b\.?v|n\.?v|a\/?s|ab|oy|oyj|as|asa|plc|pbc|pty|pte|kg|uab|sia|ou|oü|ooo|zao|pjsc|jsc|ojsc|kft|zrt|d\.?o\.?o|sp\.? ?z ?o\.?o|s\.?r\.?o|ltda|eireli|me|k\.?k|sdn|bhd|llp|lp|pvt|private)\.?$/i;
function short(name) {
  name = name.replace(/\s+/g, ' ').trim();
  for (const [pattern, nice] of known) if (pattern.test(name)) return nice;
  let last;
  do { last = name; name = name.replace(legal, '').replace(/[\s,.]+$/, ''); } while (name !== last && name.length > 3);
  return (name.length > 1 ? name : last).slice(0, 60);
}

const v4 = (s) => { const p = s.split('.'); return ((+p[0] * 256 + +p[1]) * 256 + +p[2]) * 256 + +p[3]; };
function v6(s) {
  const [head, tail] = s.split('::');
  const a = head ? head.split(':') : [], b = tail ? tail.split(':') : [];
  const all = tail === undefined ? a : [...a, ...Array(8 - a.length - b.length).fill('0'), ...b];
  return all.reduce((sum, part) => (sum << 16n) | BigInt(parseInt(part || '0', 16)), 0n);
}

const names = new Map([['', 0]]), cache = new Map();
function id(owner) {
  let known = cache.get(owner);
  if (known === undefined) { const name = short(owner); known = names.get(name); if (known === undefined) { known = names.size; names.set(name, known); } cache.set(owner, known); }
  return known;
}
// Rows that touch and have the same owner become one. A hole between two rows has no owner.
function pack(ranges, one) {
  ranges.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  const rows = [];
  const add = (start, owner) => { if (rows.length && rows[rows.length - 1][0] === start) rows.pop(); if (!rows.length || rows[rows.length - 1][1] !== owner) rows.push([start, owner]); };
  let next = null;
  for (const [from, to, owner] of ranges) {
    if (next !== null && from > next) add(next, 0);
    add(from, owner);
    if (next === null || to + one > next) next = to + one;
  }
  if (next !== null) add(next, 0);
  return rows;
}

const four = [], six = [];
for (const line of text.split('\n')) {
  const match = /^([^,]+),([^,]+),(\d+),"?(.*?)"?\r?$/.exec(line);
  if (!match || match[3] === '0' || !match[4]) continue;
  const owner = id(match[4].replace(/""/g, '"'));
  if (match[1].includes(':')) six.push([v6(match[1]) >> 64n, v6(match[2]) >> 64n, owner]);
  else four.push([v4(match[1]), v4(match[2]), owner]);
}
if (four.length < 100_000 || six.length < 20_000) throw new Error(`Only ${four.length} and ${six.length} rows. The format of the list may have changed.`);
// The registries give a network at least one block of 32 bits. When all rows in a block have one owner, the parts that the list leaves out have it too.
// Cloudflare publishes its whole blocks at https://www.cloudflare.com/ips-v6.
const blocks = new Map();
for (const [from, to, owner] of six) if (from >> 32n === to >> 32n) { const block = from >> 32n, old = blocks.get(block); blocks.set(block, old === undefined || old === owner ? owner : -1); }
const cloudflare = id('Cloudflare, Inc.');
for (const block of [0x2400cb00n, 0x26064700n, 0x2803f800n, 0x2405b500n, 0x24058100n, 0x2c0ff248n, ...Array.from({ length: 8 }, (_, i) => 0x2a0698c0n + BigInt(i))]) if ((blocks.get(block) ?? cloudflare) === cloudflare) blocks.set(block, cloudflare);
for (const [block, owner] of blocks) if (owner > 0) six.push([block << 32n, (block << 32n) | 0xffffffffn, owner]);
const rows4 = pack(four, 1).filter(([start]) => start <= 0xffffffff), rows6 = pack(six, 1n).filter(([start]) => start <= 0xffffffffffffffffn);

const list = [...names.keys()].map((name) => Buffer.from(name, 'utf8'));
const bytes = Buffer.concat(list), offsets = [0];
for (const name of list) offsets.push(offsets[offsets.length - 1] + name.length);
const u32 = (values) => { const b = Buffer.alloc(values.length * 4); values.forEach((v, i) => b.writeUInt32LE(v, i * 4)); return b; };
const u64 = (values) => { const b = Buffer.alloc(values.length * 8); values.forEach((v, i) => b.writeBigUInt64LE(v, i * 8)); return b; };
const head = Buffer.concat([Buffer.from('CSAO'), u32([1, +month.replace('-', ''), list.length, rows4.length, rows6.length, bytes.length, 0])]);
const file = Buffer.concat([head, u64(rows6.map((r) => r[0])), u32(rows4.map((r) => r[0])), u32(rows4.map((r) => r[1])), u32(rows6.map((r) => r[1])), u32(offsets), bytes]);
writeFileSync(out, file);
console.log(`${out}\n${month} · ${list.length - 1} owners · ${rows4.length} IPv4 rows · ${rows6.length} IPv6 rows · ${(file.length / 1e6).toFixed(1)} MB`);
