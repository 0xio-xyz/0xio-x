export const WINDOWS = ['m5', 'm15', 'h1', 'h6', 'h24'];
export const STABLES = new Set(['USDC', 'USDT', 'USD1', 'PYUSD', 'USDG', 'USDS', 'FDUSD', 'DAI', 'USDE', 'USDH', 'EURC']);
export const MIN_RESERVE_USD = 100_000;
export const SPIKE_USD = 50_000;
export const SPIKE_CHOICES = [25_000, 50_000, 100_000, 250_000];
export const SPIKE_OF_H1 = 0.5;
const MINT = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;

const n = (v) => {
  const x = typeof v === 'string' ? Number(v) : v;
  return typeof x === 'number' && Number.isFinite(x) ? x : null;
};
const mintOf = (id) => (typeof id === 'string' && id.startsWith('solana_') && MINT.test(id.slice(7)) ? id.slice(7) : null);

export function poolAddresses(raw) {
  if (!Array.isArray(raw?.data)) throw new Error('pools');
  return raw.data.map((p) => p?.attributes?.address).filter((a) => typeof a === 'string' && MINT.test(a));
}

export function topPoolsOf(raw, perToken = 2) {
  if (!Array.isArray(raw?.data)) throw new Error('tokens');
  const out = [];
  for (const t of raw.data) {
    const ps = t?.relationships?.top_pools?.data;
    if (!Array.isArray(ps)) continue;
    for (const p of ps.slice(0, perToken)) {
      const a = mintOf(p?.id);
      if (a) out.push(a);
    }
  }
  return out;
}

export function pools(raw) {
  if (!Array.isArray(raw?.data)) throw new Error('pools');
  const tokens = new Map();
  for (const t of Array.isArray(raw.included) ? raw.included : []) {
    const m = mintOf(t?.id);
    if (m && t.type === 'token') tokens.set(m, { mint: m, symbol: String(t.attributes?.symbol ?? '').slice(0, 16), name: String(t.attributes?.name ?? '').slice(0, 40) });
  }
  const out = [];
  for (const p of raw.data) {
    const a = p?.attributes, base = mintOf(p?.relationships?.base_token?.data?.id);
    if (!a || !base || !a.buy_volume_usd || !a.sell_volume_usd) continue;
    const windows = {};
    let ok = true;
    for (const w of WINDOWS) {
      const buy = n(a.buy_volume_usd[w]), sell = n(a.sell_volume_usd[w]);
      if (buy === null || sell === null || buy < 0 || sell < 0) ok = false;
      else windows[w] = { buy, sell };
    }
    if (!ok) continue;
    out.push({ address: a.address, base: tokens.get(base) ?? { mint: base, symbol: '', name: '' }, reserve_usd: n(a.reserve_in_usd) ?? 0, price_usd: n(a.base_token_price_usd), windows });
  }
  return out;
}

// Board CX-6: a 15 minute net flow of at least 50K USD that is at least half of the 1h net flow, either direction.
export function spike(m15, h1, minUsd = SPIKE_USD) {
  const a = m15.buy - m15.sell, b = h1.buy - h1.sell;
  if (Math.abs(a) < minUsd || Math.abs(a) < SPIKE_OF_H1 * Math.abs(b)) return null;
  return a > 0 ? 'in' : 'out';
}

export function tokens(list, { stocks = new Map(), minReserve = MIN_RESERVE_USD, minUsd = SPIKE_USD } = {}) {
  const by = new Map();
  const seen = new Set();
  for (const p of list) {
    if (seen.has(p.address)) continue;
    seen.add(p.address);
    const stock = stocks.get(p.base.mint) ?? null;
    if (STABLES.has(p.base.symbol.toUpperCase()) || (!stock && p.reserve_usd < minReserve)) continue;
    let t = by.get(p.base.mint);
    if (!t) {
      t = { mint: p.base.mint, symbol: stock ?? p.base.symbol, name: p.base.name, kind: stock ? 'stock' : 'token', price_usd: p.price_usd, pools: 0, reserve_usd: 0, windows: Object.fromEntries(WINDOWS.map((w) => [w, { buy: 0, sell: 0 }])) };
      by.set(p.base.mint, t);
    }
    t.pools += 1;
    t.reserve_usd += p.reserve_usd;
    for (const w of WINDOWS) {
      t.windows[w].buy += p.windows[w].buy;
      t.windows[w].sell += p.windows[w].sell;
    }
  }
  return [...by.values()].map((t) => {
    const net = Object.fromEntries(WINDOWS.map((w) => [w, t.windows[w].buy - t.windows[w].sell]));
    return { ...t, net, spike: spike(t.windows.m15, t.windows.h1, minUsd) };
  });
}

export function rank(rows, n = 5) {
  const byNet = [...rows].sort((a, b) => b.net.h1 - a.net.h1);
  return {
    inflows: byNet.filter((r) => r.net.h1 > 0).slice(0, n),
    outflows: byNet.filter((r) => r.net.h1 < 0).reverse().slice(0, n),
    stocks: rows.filter((r) => r.kind === 'stock').sort((a, b) => b.net.h1 - a.net.h1),
    spikes: rows.filter((r) => r.spike).sort((a, b) => Math.abs(b.net.m15) - Math.abs(a.net.m15)),
    net_h1_usd: rows.reduce((s, r) => s + r.net.h1, 0),
  };
}
