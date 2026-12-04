import { b58decode, b58encode, fromBase64 } from './markets.js';

export const MAX_TX_BYTES = 1232;
export const COMPUTE_BUDGET = 'ComputeBudget111111111111111111111111111111';
export const TOKEN = 'TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA';
export const TOKEN_2022 = 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb';
export const ATA = 'ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL';

export const key32 = (s) => typeof s === 'string' && /^[1-9A-HJ-NP-Za-km-z]{32,44}$/.test(s) && b58decode(s)?.length === 32;

function compact(d, o) {
  let v = 0;
  for (let s = 0; s <= 14; s += 7) {
    if (o.i >= d.length) return null;
    const b = d[o.i++];
    v |= (b & 0x7f) << s;
    if (b < 0x80) return v;
  }
  return null;
}

export function parseV0(bytes) {
  const o = { i: 0 };
  const n = compact(bytes, o);
  if (n === null || n < 1 || n > 8 || bytes.length < o.i + 64 * n + 4) return null;
  const sigs = [];
  for (let k = 0; k < n; k++) sigs.push(bytes.subarray(o.i + 64 * k, o.i + 64 * k + 64));
  o.i += 64 * n;
  const start = o.i;
  if (bytes[o.i++] !== 0x80) return null;
  const header = [bytes[o.i], bytes[o.i + 1], bytes[o.i + 2]];
  o.i += 3;
  const nk = compact(bytes, o);
  if (nk === null || nk < header[0] || bytes.length < o.i + 32 * nk + 32) return null;
  const keys = [];
  for (let k = 0; k < nk; k++) keys.push(b58encode(bytes.subarray(o.i + 32 * k, o.i + 32 * k + 32)));
  o.i += 32 * nk + 32;
  const ni = compact(bytes, o);
  if (ni === null) return null;
  const programs = [];
  for (let k = 0; k < ni; k++) {
    if (o.i >= bytes.length) return null;
    const p = bytes[o.i++];
    const na = compact(bytes, o);
    if (na === null || o.i + na > bytes.length) return null;
    o.i += na;
    const dl = compact(bytes, o);
    if (dl === null || o.i + dl > bytes.length || p >= nk) return null;
    o.i += dl;
    programs.push(keys[p]);
  }
  const nl = compact(bytes, o);
  if (nl === null) return null;
  for (let k = 0; k < nl; k++) {
    o.i += 32;
    for (let j = 0; j < 2; j++) {
      const c = compact(bytes, o);
      if (c === null) return null;
      o.i += c;
    }
    if (o.i > bytes.length) return null;
  }
  if (o.i !== bytes.length) return null;
  return { sigs, header, keys, programs, message: bytes.subarray(start) };
}

async function verified(sig, message, key) {
  try {
    const k = await crypto.subtle.importKey('raw', b58decode(key), { name: 'Ed25519' }, false, ['verify']);
    return await crypto.subtle.verify({ name: 'Ed25519' }, k, sig, message);
  } catch {
    return false;
  }
}

// The app signs slot 0; Lander alone fills slot 1. Anything else is refused before it leaves the Worker.
export async function sendProblem(b64, { lander, router }) {
  if (typeof b64 !== 'string' || b64.length === 0) return 'invalid transaction';
  if (b64.length > 4 * Math.ceil(MAX_TX_BYTES / 3)) return 'too large';
  if (b64.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b64)) return 'invalid transaction';
  const bytes = fromBase64(b64);
  if (bytes.length > MAX_TX_BYTES) return 'too large';
  const tx = parseV0(bytes);
  if (!tx) return 'invalid transaction';
  if (tx.sigs.length !== 2 || tx.header[0] !== 2 || tx.header[1] !== 1) return 'signers';
  if (tx.keys[1] !== lander) return 'signers';
  if (tx.sigs[1].some((b) => b !== 0)) return 'signers';
  const allowed = new Set([COMPUTE_BUDGET, router, TOKEN, TOKEN_2022, ATA]);
  if (!tx.programs.includes(router) || tx.programs.some((p) => !allowed.has(p))) return 'program';
  if (!(await verified(tx.sigs[0], tx.message, tx.keys[0]))) return 'signature';
  return null;
}

export const signatureOf = (b64) => {
  const bytes = fromBase64(b64);
  return b58encode(bytes.subarray(1, 65));
};

export function feeAccountReady(info, { mint, owner }) {
  const v = info?.value;
  const b = v?.data?.[0];
  if (!v || (v.owner !== TOKEN_2022 && v.owner !== TOKEN) || typeof b !== 'string') return false;
  const d = fromBase64(b);
  return d.length >= 165 && b58encode(d.subarray(0, 32)) === mint && b58encode(d.subarray(32, 64)) === owner && d[108] === 1;
}
