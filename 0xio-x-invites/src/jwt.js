const ISSUER = 'privy.io';
const JWKS_TTL = 3600;
const REFETCH_GAP = 60;
const SKEW = 60;

const enc = new TextEncoder();
const dec = new TextDecoder();

export function b64url(s) {
  const pad = s.length % 4 === 2 ? '==' : s.length % 4 === 3 ? '=' : s.length % 4 === 0 ? '' : null;
  if (pad === null || !/^[A-Za-z0-9_-]*$/.test(s)) throw new Error('b64');
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/') + pad);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export const jwksUrl = (appId) => `https://auth.privy.io/api/v1/apps/${encodeURIComponent(appId)}/jwks.json`;

export function jwksCache(fetcher = (u) => fetch(u, { cf: { cacheTtl: 600 } })) {
  const apps = new Map();
  const load = async (appId, now) => {
    const res = await fetcher(jwksUrl(appId));
    if (!res.ok) throw new Error('jwks');
    const body = await res.json();
    const keys = new Map();
    for (const k of Array.isArray(body?.keys) ? body.keys : []) {
      if (k.kty !== 'EC' || k.crv !== 'P-256' || (k.alg && k.alg !== 'ES256') || (k.use && k.use !== 'sig')) continue;
      const key = await crypto.subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: k.x, y: k.y, ext: true }, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
      keys.set(k.kid ?? '', key);
    }
    const entry = { keys, at: now };
    apps.set(appId, entry);
    return entry;
  };
  return async (appId, kid, now) => {
    let entry = apps.get(appId);
    if (!entry || now - entry.at > JWKS_TTL) entry = await load(appId, now);
    if (kid !== undefined && !entry.keys.has(kid) && now - entry.at > REFETCH_GAP) entry = await load(appId, now);
    if (kid === undefined) return [...entry.keys.values()];
    return entry.keys.has(kid) ? [entry.keys.get(kid)] : [];
  };
}

export async function verifyPrivyToken(token, { appIds, keysFor, now = Math.floor(Date.now() / 1000) }) {
  if (typeof token !== 'string' || token.length > 4096) return null;
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  let header, payload, sig;
  try {
    header = JSON.parse(dec.decode(b64url(parts[0])));
    payload = JSON.parse(dec.decode(b64url(parts[1])));
    sig = b64url(parts[2]);
  } catch {
    return null;
  }
  if (!header || header.alg !== 'ES256' || sig.length !== 64) return null;
  if (!payload || typeof payload !== 'object') return null;
  const aud = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  const appId = aud.find((a) => typeof a === 'string' && appIds.includes(a));
  if (!appId) return null;
  if (payload.iss !== ISSUER) return null;
  if (typeof payload.exp !== 'number' || payload.exp <= now) return null;
  if (typeof payload.iat === 'number' && payload.iat > now + SKEW) return null;
  if (typeof payload.nbf === 'number' && payload.nbf > now + SKEW) return null;
  if (typeof payload.sub !== 'string' || !/^did:privy:[A-Za-z0-9]{1,64}$/.test(payload.sub)) return null;
  const keys = await keysFor(appId, typeof header.kid === 'string' ? header.kid : undefined, now);
  const data = enc.encode(parts[0] + '.' + parts[1]);
  for (const key of keys) {
    if (await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, sig, data)) return { sub: payload.sub, appId, exp: payload.exp, wallets: solanaWallets(payload.linked_accounts) };
  }
  return null;
}

export function solanaWallets(linked) {
  let list = linked;
  if (typeof list === 'string') {
    try {
      list = JSON.parse(list);
    } catch {
      return null;
    }
  }
  if (!Array.isArray(list)) return null;
  return new Set(list.filter((a) => a && a.type === 'wallet' && a.chain_type === 'solana' && typeof a.address === 'string').map((a) => a.address));
}
