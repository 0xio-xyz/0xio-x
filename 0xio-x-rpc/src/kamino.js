import { b58decode, b58encode, fromBase64 } from './markets.js';

export const LEND_MARKET_SIZE = 4664;
const DISC = [246, 114, 50, 98, 72, 157, 28, 120];
const NAME = /^[\x20-\x7e]{1,32}$/;

export const isKey = (s) => typeof s === 'string' && s.length >= 32 && s.length <= 44 && b58decode(s)?.length === 32;

export function lendMarket(a, program) {
  const b = a?.data?.[0];
  if (a?.owner !== program || typeof b !== 'string') return null;
  const d = fromBase64(b);
  if (d.length !== LEND_MARKET_SIZE || DISC.some((x, i) => d[i] !== x)) return null;
  const raw = d.subarray(3248, 3280), end = raw.indexOf(0);
  const name = new TextDecoder().decode(end < 0 ? raw : raw.subarray(0, end)).trim();
  return { owner: b58encode(d.subarray(24, 56)), name: NAME.test(name) ? name : '' };
}

export const marketLabel = (name, primary) => (primary ? 'Main' : name.replace(/\s+market$/i, '').trim());

export function kaminoList(body, owner) {
  if (!Array.isArray(body)) return null;
  const seen = new Set();
  const out = [];
  for (const m of body.slice(0, 256)) {
    if (!m || m.isVisibleInUi !== true || m.isCurated !== false || m.lendingMarketOwner !== owner || !isKey(m.lendingMarket) || seen.has(m.lendingMarket)) continue;
    seen.add(m.lendingMarket);
    out.push({ address: m.lendingMarket });
  }
  return out;
}

export function supplyUsd(body) {
  if (!Array.isArray(body) || body.length === 0 || body.length > 128) return null;
  let sum = 0;
  for (const r of body) {
    const v = Number(r?.totalSupplyUsd);
    if (!Number.isFinite(v) || v < 0) return null;
    sum += v;
  }
  return sum;
}

export function pickMarkets(list, sizes, { anchor, min }) {
  const big = list.filter((m) => m.address !== anchor && (sizes.get(m.address) ?? -1) >= min);
  big.sort((a, b) => sizes.get(b.address) - sizes.get(a.address) || (a.address < b.address ? -1 : 1));
  return [anchor, ...big.map((m) => m.address)];
}
