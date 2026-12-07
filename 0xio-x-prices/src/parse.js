export class BadData extends Error {
  constructor(what) {
    super('bad upstream data: ' + what);
  }
}

const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const iso = (s) => new Date(s * 1000).toISOString();

export function prices(raw, assets) {
  if (!raw || typeof raw !== 'object') throw new BadData('prices');
  const out = {};
  const missing = [];
  for (const [symbol, a] of Object.entries(assets)) {
    const r = raw[a.cg];
    const price = num(r?.usd), change = num(r?.usd_24h_change), volume = num(r?.usd_24h_vol), at = num(r?.last_updated_at);
    if (price === null || price <= 0 || change === null || change <= -100 || volume === null || volume < 0 || at === null || at <= 0) {
      missing.push(symbol);
      continue;
    }
    out[symbol] = { id: a.cg, kind: a.kind, price, change_24h_pct: change, volume_24h_usd: volume, updated_at: iso(at) };
  }
  if (!Object.keys(out).length) throw new BadData('prices empty');
  return { prices: out, missing };
}

export function series(raw, min = 8) {
  const p = raw?.prices;
  if (!Array.isArray(p)) throw new BadData('chart');
  const vol = new Map();
  if (Array.isArray(raw.total_volumes)) for (const v of raw.total_volumes) if (num(v?.[0]) !== null && num(v?.[1]) !== null && v[1] >= 0) vol.set(v[0], v[1]);
  const pts = [];
  let last = -Infinity;
  for (const x of p) {
    const t = num(x?.[0]), v = num(x?.[1]);
    if (t === null || v === null || v <= 0 || t <= last) continue;
    pts.push([t, v, vol.get(t) ?? null]);
    last = t;
  }
  if (pts.length < min) throw new BadData('chart too short');
  return pts;
}

export function downsample(pts, max = 200) {
  if (pts.length <= max) return pts;
  const out = [];
  const step = (pts.length - 1) / (max - 1);
  for (let i = 0; i < max; i++) out.push(pts[Math.round(i * step)]);
  return out;
}

export function realizedVolatility(closes) {
  const r = [];
  for (let i = 1; i < closes.length; i++) r.push(Math.log(closes[i] / closes[i - 1]));
  if (r.length < 2) throw new BadData('volatility');
  const m = r.reduce((a, b) => a + b, 0) / r.length;
  const v = r.reduce((a, b) => a + (b - m) * (b - m), 0) / (r.length - 1);
  return Math.sqrt(v) * Math.sqrt(365) * 100;
}

export function dominance(raw) {
  const d = raw?.data;
  const v = num(d?.market_cap_percentage?.btc), at = num(d?.updated_at);
  if (v === null || v <= 0 || v >= 100 || at === null) throw new BadData('global');
  return { value_pct: v, updated_at: iso(at) };
}

// Upstream has reported a single asset's open interest at tens of trillions; no real market is near this.
const MAX_VENUE_OI = 5e11, MAX_ASSET_OI = 1e12;

export function perps(raw, coins, now, maxAgeS = 3600) {
  if (!Array.isArray(raw)) throw new BadData('derivatives');
  const out = {};
  let total = 0;
  const symbols = Object.keys(coins);
  for (const s of symbols) {
    let oi = 0, weighted = 0, venues = 0;
    for (const t of raw) {
      if (t?.coin_id !== coins[s] || t?.contract_type !== 'perpetual') continue;
      const f = num(t.funding_rate), o = num(t.open_interest), at = num(t.last_traded_at);
      if (f === null || o === null || o <= 0 || o > MAX_VENUE_OI || at === null || now / 1000 - at > maxAgeS || Math.abs(f) > 5) continue;
      oi += o;
      weighted += f * o;
      venues += 1;
    }
    if (!venues) continue;
    out[s] = { funding_rate_pct: weighted / oi, open_interest_usd: oi, venues };
    total += oi;
  }
  if (!Object.keys(out).length) throw new BadData('derivatives empty');
  return { markets: out, open_interest_usd: total, missing: symbols.filter((s) => !out[s]) };
}

const str = (v) => (typeof v === 'string' && v.length ? v : null);

export function tokensVariants(raw) {
  if (!Array.isArray(raw?.variants)) throw new BadData('variants');
  const out = [];
  for (const v of raw.variants) {
    if (typeof v?.mint !== 'string') continue;
    const m = v.market ?? {};
    out.push({
      mint: v.mint,
      kind: str(v.kind),
      label: str(v.label),
      symbol: str(v.symbol),
      name: str(v.name),
      tier: str(v.stockVariantTier),
      liquidityTier: str(v.liquidityTier),
      liquidity: num(m.liquidity),
      price: num(m.price),
      change: num(m.priceChange24hPercent),
      volume: num(m.volume24hUSD),
      advisory: v.advisory?.status ? { status: String(v.advisory.status), reason: str(v.advisory.reason) } : null,
      logoURI: str(m.logoURI),
    });
  }
  if (!out.length) throw new BadData('variants empty');
  return out;
}

export function tokensSnapshots(raw) {
  if (!Array.isArray(raw)) throw new BadData('snapshots');
  const out = {};
  for (const r of raw) {
    const t = r?.token;
    if (!r?.hasMarket || !t) continue;
    const price = num(t.price), change = num(t.priceChange24hPercent), volume = num(t.volume24hUSD), at = num(t.lastFetchedAt);
    if (price === null || price <= 0 || change === null || change <= -100 || volume === null || volume < 0) continue;
    out[r.address] = { price, change, volume, liquidity: num(t.liquidity), updated_at: at ? new Date(at).toISOString() : null, logoURI: str(t.logoURI) };
  }
  return out;
}

export function tokensCandles(raw, min = 8) {
  if (!Array.isArray(raw?.candles)) throw new BadData('candles');
  const out = [];
  let last = -Infinity;
  for (const c of raw.candles) {
    const t = num(c?.time), o = num(c?.open), h = num(c?.high), l = num(c?.low), cl = num(c?.close), v = num(c?.volume);
    if (t === null || t <= last || [o, h, l, cl].some((x) => x === null || x <= 0)) continue;
    out.push([t * 1000, cl, v, o, Math.max(h, o, cl), Math.min(l, o, cl)]);
    last = t;
  }
  if (out.length < min) throw new BadData('candles too short');
  return out;
}

export function tokensRisk(raw) {
  const r = raw?.risk;
  if (!r || typeof r.ok !== 'boolean') throw new BadData('risk');
  const advisory = r.advisory?.status ? { status: String(r.advisory.status), reason: str(r.advisory.reason) } : null;
  if (!r.ok) return { scored: false, grade: null, score: null, label: null, tone: null, reason: str(r.message) ?? 'not found', caps: [], advisory, advisory_status: str(r.advisoryStatus), last_updated_at: null };
  const s = r.marketScore;
  if (!s || typeof s.hasInsufficientData !== 'boolean') throw new BadData('risk score');
  const scored = !s.hasInsufficientData && ['A', 'B', 'C'].includes(s.grade) && num(s.score) !== null;
  return {
    scored,
    grade: scored ? s.grade : null,
    score: scored ? s.score : null,
    label: str(s.label),
    tone: scored ? str(s.tone) : null,
    reason: scored ? null : str(s.insufficientDataReason) ?? 'insufficient data',
    caps: Array.isArray(s.caps) ? s.caps.filter((c) => typeof c === 'string') : [],
    advisory,
    advisory_status: str(r.advisoryStatus),
    last_updated_at: num(r.lastUpdatedAt) ? new Date(r.lastUpdatedAt).toISOString() : null,
  };
}

export function assetImage(raw) {
  return str((raw?.asset ?? raw)?.imageUrl);
}

export function globalMarket(raw) {
  const d = raw?.data;
  const cap = num(d?.total_market_cap?.usd), change = num(d?.market_cap_change_percentage_24h_usd), dom = num(d?.market_cap_percentage?.btc);
  if (cap === null || cap <= 0 || change === null) throw new BadData('global');
  return { market_cap_usd: cap, change_24h_pct: change, btc_dominance_pct: dom };
}

export function fearGreed(raw) {
  const r = raw?.data?.[0];
  const v = Number(r?.value), at = Number(r?.timestamp);
  if (!Number.isFinite(v) || v < 0 || v > 100 || !Number.isFinite(at)) throw new BadData('fng');
  return { value: v, label: typeof r.value_classification === 'string' ? r.value_classification : null, updated_at: iso(at) };
}

export function trendingPools(raw, n = 5) {
  if (!Array.isArray(raw?.data)) throw new BadData('trending');
  const out = [];
  for (const p of raw.data) {
    const a = p?.attributes, base = p?.relationships?.base_token?.data?.id;
    const price = Number(a?.base_token_price_usd), change = Number(a?.price_change_percentage?.h24), vol = Number(a?.volume_usd?.h24);
    const mint = typeof base === 'string' && base.startsWith('solana_') ? base.slice(7) : null;
    if (!a?.name || !Number.isFinite(price) || price <= 0) continue;
    out.push({ name: String(a.name).slice(0, 40), mint, price_usd: price, change_24h_pct: Number.isFinite(change) ? change : null, volume_24h_usd: Number.isFinite(vol) ? vol : null });
    if (out.length === n) break;
  }
  if (!out.length) throw new BadData('trending empty');
  return { pools: out };
}

export function ohlc(raw, min = 100) {
  if (!Array.isArray(raw)) throw new BadData('ohlc');
  const out = [];
  let last = -Infinity;
  for (const c of raw) {
    const t = num(c?.[0]), o = num(c?.[1]), h = num(c?.[2]), l = num(c?.[3]), cl = num(c?.[4]);
    if (t === null || t <= last || [o, h, l, cl].some((x) => x === null || x <= 0)) continue;
    out.push([t, o, h, l, cl]);
    last = t;
  }
  if (out.length < min) throw new BadData('ohlc too short');
  return out;
}

export function underlyings(raw, coins) {
  if (!Array.isArray(raw)) throw new BadData('underlyings');
  const out = {};
  for (const [s, id] of Object.entries(coins)) {
    const r = raw.find((x) => x?.id === id && x?.underlying_type === 'coin');
    const f = num(r?.funding_rate), oi = num(r?.open_interest), px = num(r?.current_price);
    if (f === null || Math.abs(f) > 5 || oi === null || oi <= 0 || oi > MAX_ASSET_OI) continue;
    out[s] = {
      funding_rate_pct: f,
      open_interest_usd: oi,
      open_interest_change_1h_pct: num(r.open_interest_change_percentage_1h),
      open_interest_change_24h_pct: num(r.open_interest_change_percentage_24h),
      price: px !== null && px > 0 ? px : null,
      price_change_24h_pct: num(r.price_change_percentage_24h),
      volume_24h_usd: num(r.total_volume),
    };
  }
  if (!Object.keys(out).length) throw new BadData('underlyings empty');
  return out;
}

const SENTIMENTS = new Set(['extreme_fear', 'fear', 'neutral', 'greed', 'extreme_greed']);

export function moodNow(raw) {
  const f = raw?.data?.fear_and_greed_index;
  const v = num(f?.value), at = num(raw?.data?.updated_at);
  if (v === null || v < 0 || v > 100 || !SENTIMENTS.has(f?.sentiment)) throw new BadData('mood');
  return { value: v, sentiment: f.sentiment, updated_at: at ? iso(at) : null };
}

export function moodChart(raw, min = 7) {
  const p = raw?.fear_and_greed;
  if (!Array.isArray(p)) throw new BadData('mood chart');
  const out = [];
  let last = -Infinity;
  for (const x of p) {
    const t = num(x?.[0]), v = num(x?.[1]);
    if (t === null || t <= last || v === null || v < 0 || v > 100 || !SENTIMENTS.has(x?.[2])) continue;
    out.push([t, v, x[2]]);
    last = t;
  }
  if (out.length < min) throw new BadData('mood chart too short');
  return out;
}

const MINT = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;

export function jupiterTokens(raw, mints, now, maxAgeMs) {
  if (!Array.isArray(raw)) throw new BadData('jupiter');
  const want = new Set(mints);
  const out = {};
  for (const t of raw) {
    if (!want.has(t?.id)) continue;
    const s = t.stats24h;
    const price = num(t.usdPrice), change = num(s?.priceChange), buy = num(s?.buyVolume), sell = num(s?.sellVolume), at = Date.parse(t.updatedAt);
    if (price === null || price <= 0 || change === null || change <= -100 || buy === null || buy < 0 || sell === null || sell < 0 || !Number.isFinite(at) || now - at > maxAgeMs) continue;
    out[t.id] = { price, change, volume: buy + sell, liquidity: num(t.liquidity), updated_at: new Date(at).toISOString() };
  }
  if (!Object.keys(out).length) throw new BadData('jupiter empty');
  return out;
}

export function jupiterMint(raw, query, kind) {
  if (!Array.isArray(raw)) throw new BadData('jupiter search');
  const q = query.toUpperCase();
  const ok = raw.filter((t) => {
    const sym = typeof t?.symbol === 'string' ? t.symbol.toUpperCase() : null;
    if (!MINT.test(t?.id ?? '') || t.isVerified !== true || !Array.isArray(t.tags)) return false;
    return kind === 'stock' ? t.tags.includes('xstocks') && sym === q : t.tags.includes('strict') && (sym === q || sym === 'W' + q);
  });
  const best = ok.sort((a, b) => (num(b.liquidity) ?? 0) - (num(a.liquidity) ?? 0))[0];
  if (!best) throw new BadData('jupiter no mint');
  return best.id;
}

export function geckoPool(raw, mint, minReserve = 100000) {
  if (!Array.isArray(raw?.data)) throw new BadData('pools');
  const id = 'solana_' + mint;
  const best = raw.data
    .map((p) => ({ pool: p?.attributes?.address, reserve: Number(p?.attributes?.reserve_in_usd), volume: Number(p?.attributes?.volume_usd?.h24), base: p?.relationships?.base_token?.data?.id, quote: p?.relationships?.quote_token?.data?.id }))
    .filter((p) => MINT.test(p.pool ?? '') && (p.base === id || p.quote === id) && Number.isFinite(p.reserve) && p.reserve >= minReserve && Number.isFinite(p.volume) && p.volume > 0)
    .sort((a, b) => b.volume - a.volume)[0];
  if (!best) throw new BadData('no pool');
  return { pool: best.pool, reserve_usd: best.reserve, volume_24h_usd: best.volume };
}

export function geckoOhlcv(raw, mint, min = 8) {
  const list = raw?.data?.attributes?.ohlcv_list, m = raw?.meta;
  if (!Array.isArray(list) || (m?.base?.address !== mint && m?.quote?.address !== mint)) throw new BadData('ohlcv');
  const out = [];
  let last = -Infinity;
  for (const c of [...list].sort((a, b) => (num(a?.[0]) ?? 0) - (num(b?.[0]) ?? 0))) {
    const t = num(c?.[0]), o = num(c?.[1]), h = num(c?.[2]), l = num(c?.[3]), cl = num(c?.[4]), v = num(c?.[5]);
    if (t === null || t <= last || [o, h, l, cl].some((x) => x === null || x <= 0)) continue;
    out.push([t * 1000, cl, v !== null && v >= 0 ? v : null, o, Math.max(h, o, cl), Math.min(l, o, cl)]);
    last = t;
  }
  if (out.length < min) throw new BadData('ohlcv too short');
  return out;
}
