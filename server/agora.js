// Agora voice tokens (AccessToken2, "007..."). The App ID and the App Certificate come from Render's
// environment (AGORA_APPID / AGORA_CERT); the certificate never leaves the server. Agora's own
// `agora-token` package is used when it is installed (package.json), otherwise the same algorithm
// written out here (Agora's open-source DynamicKey: HMAC-SHA256 signing, little-endian packing, zlib).
const crypto = require('crypto');
const zlib = require('zlib');

const APP = String(process.env.AGORA_APPID || '').trim();
const CERT = String(process.env.AGORA_CERT || '').trim();
const TTL = 6 * 3600; // seconds; the phone asks for a new one when Agora says it is running out

let official = null;
try { official = require('agora-token'); } catch (e) { /* not installed: the built-in builder */ }

// ---- the built-in AccessToken2 builder
class Buf {
  constructor() { this.parts = []; }
  u16(v) { const b = Buffer.alloc(2); b.writeUInt16LE(v >>> 0); this.parts.push(b); return this; }
  u32(v) { const b = Buffer.alloc(4); b.writeUInt32LE(v >>> 0); this.parts.push(b); return this; }
  bytes(b) { this.u16(b.length); this.parts.push(b); return this; }
  str(s) { return this.bytes(Buffer.from(String(s), 'utf8')); }
  map32(m) { // a tree map of uint16 -> uint32, keys in order
    const ks = Object.keys(m).map(Number).sort((a, b) => a - b);
    this.u16(ks.length);
    for (const k of ks) this.u16(k).u32(m[k]);
    return this;
  }
  pack() { return Buffer.concat(this.parts); }
}
const hmac = (k, msg) => crypto.createHmac('sha256', k).update(msg).digest();

function build007(appId, cert, channel, uid, expire, issueTs, salt) {
  issueTs = issueTs || Math.floor(Date.now() / 1000);
  salt = salt || (Math.floor(Math.random() * 99999999) + 1);
  // the RTC service (type 1): join, publish audio / video / data, each valid for `expire` seconds
  const privs = { 1: expire, 2: expire, 3: expire, 4: expire };
  const service = Buffer.concat([
    new Buf().u16(1).pack(),
    new Buf().map32(privs).pack(),
    new Buf().str(channel).str(uid === 0 ? '' : String(uid)).pack(),
  ]);
  let signing = hmac(new Buf().u32(issueTs).pack(), Buffer.from(cert, 'utf8'));
  signing = hmac(new Buf().u32(salt).pack(), signing);
  const info = Buffer.concat([new Buf().str(appId).u32(issueTs).u32(expire).u32(salt).u16(1).pack(), service]);
  const sig = hmac(signing, info);
  const content = Buffer.concat([new Buf().bytes(sig).pack(), info]);
  return '007' + zlib.deflateSync(content).toString('base64');
}

// A player's Agora uid: FNV-1a (32 bit) of the lowercase username, never 0. The phone works out the
// same number (Voice.uid in scripts/voice.gd), so names and voices line up with no lookup.
function uidOf(name) {
  let h = 2166136261;
  for (const b of Buffer.from(String(name).toLowerCase(), 'utf8')) {
    h ^= b;
    h = Math.imul(h, 16777619) >>> 0;
  }
  return h === 0 ? 1 : h;
}

function enabled() { return APP !== '' && CERT !== ''; }

function token(channel, uid) {
  if (!enabled()) return '';
  if (official && official.RtcTokenBuilder) {
    try {
      return official.RtcTokenBuilder.buildTokenWithUid(APP, CERT, channel, uid, official.RtcRole.PUBLISHER, TTL, TTL);
    } catch (e) { /* fall through to the built-in one */ }
  }
  return build007(APP, CERT, channel, uid, TTL);
}

module.exports = { APP, enabled, token, uidOf, build007 };
