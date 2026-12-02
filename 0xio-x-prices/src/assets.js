export const ASSETS = {
  BTC: { asset: 'bitcoin', cg: 'bitcoin', kind: 'crypto' },
  ETH: { asset: 'ethereum', cg: 'ethereum', kind: 'crypto' },
  SOL: { asset: 'solana', cg: 'solana', kind: 'crypto' },
  AAPL: { asset: 'apple', cg: 'apple-xstock', kind: 'stock' },
  NVDA: { asset: 'nvidia', cg: 'nvidia-xstock', kind: 'stock' },
  TSLA: { asset: 'tesla', cg: 'tesla-xstock', kind: 'stock' },
  SPY: { asset: 'sp500', cg: 'sp500-xstock', kind: 'stock' },
  USDC: { asset: 'usd', cg: 'usd-coin', kind: 'stable', symbol: 'USDC' },
  USDT: { asset: 'usd', cg: 'tether', kind: 'stable', symbol: 'USDT' },
};

export const PERPS = ['BTC', 'ETH', 'SOL'];

const SYMBOL = /^[A-Z0-9]{1,12}$/;
const ID = /^[a-z0-9-]{1,80}$/;
const MINT = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
const KINDS = new Set(['crypto', 'stock', 'stable']);
const FLAGGED = new Set(['compromised', 'blocked']);
const DERIVED = new Set(['yield', 'leveraged']);

export const isMint = (s) => typeof s === 'string' && MINT.test(s);

export function assetMap(env) {
  if (!env?.ASSET_IDS) return ASSETS;
  try {
    const m = JSON.parse(env.ASSET_IDS);
    const out = {};
    for (const [s, a] of Object.entries(m)) {
      if (!SYMBOL.test(s) || !ID.test(a?.asset) || !ID.test(a?.cg) || !KINDS.has(a?.kind)) continue;
      if (a.mint !== undefined && !isMint(a.mint)) continue;
      if (a.symbol !== undefined && !/^[A-Za-z0-9.]{1,16}$/.test(a.symbol)) continue;
      out[s] = { asset: a.asset, cg: a.cg, kind: a.kind, ...(a.mint ? { mint: a.mint } : {}), ...(a.symbol ? { symbol: a.symbol } : {}) };
    }
    return Object.keys(out).length ? out : ASSETS;
  } catch {
    return ASSETS;
  }
}

const isXStock = (v) => v.label === 'xStock' || /xStock$/.test(v.name ?? '');

export function pickVariant(variants, spec) {
  const usable = variants.filter((v) => isMint(v.mint) && !FLAGGED.has(v.advisory?.status));
  if (spec.mint) {
    const v = variants.find((x) => x.mint === spec.mint);
    return v ? { variant: v, by: 'pinned' } : null;
  }
  const byLiquidity = (a, b) => (b.liquidity ?? 0) - (a.liquidity ?? 0);
  if (spec.symbol) {
    const v = usable.filter((x) => x.symbol === spec.symbol).sort(byLiquidity)[0];
    return v ? { variant: v, by: 'symbol' } : null;
  }
  if (spec.kind === 'stock') {
    const v = usable.filter(isXStock).sort(byLiquidity)[0];
    if (v) return { variant: v, by: 'xstock' };
  }
  const v = usable.filter((x) => !DERIVED.has(x.kind)).sort(byLiquidity)[0];
  return v ? { variant: v, by: 'liquidity' } : null;
}
