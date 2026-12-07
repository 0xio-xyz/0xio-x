import { assetMap, isMint, pickVariant, PERPS } from './assets.js';
import pkg from '../package.json' with { type: 'json' };
import { makeStore } from './edge/cache.js';
import { makeLogos } from './sources/logo.js';
import * as crowd from './feeds/crowding.js';
import * as flowm from './feeds/flow.js';
import * as odds from './feeds/odds.js';
import * as parse from './parse.js';
import { makeLimiter } from './edge/ratelimit.js';
import { GECKOTERMINAL, JUPITER, makeKeyless, perMinute } from './sources/keyless.js';
import { makeTokens, pool, sleep } from './sources/tokens.js';
import { makeUpstream, proState } from './sources/upstream.js';

export const RANGES = {
  '1d': { days: 1, interval: '15m', gecko: 'minute?aggregate=15&limit=96', ttlMs: 5 * 60 * 1000 },
  '1w': { days: 7, interval: '1H', gecko: 'hour?aggregate=1&limit=168', ttlMs: 10 * 60 * 1000 },
  '1m': { days: 30, interval: '4H', gecko: 'hour?aggregate=4&limit=180', ttlMs: 15 * 60 * 1000 },
  '1y': { days: 365, interval: '1D', gecko: 'day?aggregate=1&limit=365', ttlMs: 15 * 60 * 1000 },
};
const TTL = {
  prices: 15 * 1000,
  market: 60 * 1000,
  volatility: 10 * 60 * 1000,
  variants: 30 * 60 * 1000,
  risk: 10 * 60 * 1000,
  asset: 24 * 3600 * 1000,
  ohlc: 3600 * 1000,
  funding: 3 * 60 * 1000,
  spot: 30 * 1000,
  flow: 60 * 1000,
  flowTop: 10 * 60 * 1000,
  flowStockPools: 30 * 60 * 1000,
  flowStocks: 24 * 3600 * 1000,
  mood: 5 * 60 * 1000,
  moodChart: 60 * 60 * 1000,
  mint: 24 * 3600 * 1000,
  pool: 24 * 3600 * 1000,
};
const MAX_POINTS = 200;
const SNAPSHOT_MAX_AGE_MS = 10 * 60 * 1000;
const FAN_OUT = 3;
const MAX_CHART_GAP = 0.1;

const CORS = {
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, OPTIONS',
  'access-control-allow-headers': 'content-type',
  'access-control-max-age': '86400',
};

function json(body, status = 200, extra = {}) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json; charset=utf-8', ...CORS, ...extra } });
}

const iso = (ms) => new Date(ms).toISOString();
const OWN = new Set(['tokens', 'jupiter', 'geckoterminal']);
const source = (tier) => (OWN.has(tier) ? tier : tier === 'pro' ? 'coingecko-pro' : tier === 'free' ? 'coingecko-free' : 'cache');
const prec = (x, n = 8) => (Number.isFinite(x) ? Number(x.toPrecision(n)) : null);
const shapeOdds = (o) => o && { odds: Number(o.odds.toFixed(4)), level: o.level, liq: prec(o.liq), away: Number(o.away.toFixed(3)) };
const logoPath = (mint) => (mint ? `/v1/logo/${mint}` : null);

export function createApp({ env, fetchImpl = fetch, cache = null, kv = null, now = Date.now, wait = sleep, random = Math.random }) {
  const assets = assetMap(env);
  const upstream = makeUpstream({ env, fetchImpl, now });
  const tokens = makeTokens({ env, fetchImpl, now, wait, random });
  const jupKey = typeof env?.JUPITER_API_KEY === 'string' && env.JUPITER_API_KEY.length > 0;
  const jupiter = makeKeyless({ name: 'jupiter', base: JUPITER, fetchImpl, now, perMinute: perMinute(env?.JUPITER_PER_MINUTE, jupKey ? 60 : 30), windowMs: 10 * 1000, headers: jupKey ? { 'x-api-key': env.JUPITER_API_KEY } : {} });
  const gecko = makeKeyless({ name: 'geckoterminal', base: GECKOTERMINAL, fetchImpl, now, perMinute: perMinute(env?.GECKOTERMINAL_PER_MINUTE, 5) });
  const store = makeStore({ cache, kv, now, lastGoodEveryMs: Number(env?.LAST_GOOD_EVERY_MIN) > 0 ? Number(env.LAST_GOOD_EVERY_MIN) * 60 * 1000 : undefined });
  const logos = makeLogos({ fetchImpl, kv, now });
  const limiter = makeLimiter({ binding: env?.IP_LIMIT, perMinute: Number(env?.RATE_LIMIT_PER_MINUTE) || 120, now });
  const tokenPrices = () => env?.MARKET_SOURCE !== 'coingecko' && tokens.usable();
  const assetIds = [...new Set(Object.values(assets).map((a) => a.asset))];
  let lastServed = null;
  const served = { prices: null, chart: null };
  let spotSeen = null;

  const load = (path, fn) => async () => {
    const { data, tier } = await upstream.get(path);
    return { value: fn(data), tier };
  };

  function track(e, what) {
    lastServed = e.stale ? 'cache' : e.tier;
    if (what) served[what] = lastServed;
    return e;
  }

  async function variantsOf(asset) {
    return store.get(`variants:${asset}`, TTL.variants, async () => ({ value: parse.tokensVariants(await tokens.get(`/assets/${asset}/variants`)), tier: 'tokens' }));
  }

  async function resolve(symbol) {
    const spec = assets[symbol];
    try {
      const e = await variantsOf(spec.asset);
      return { spec, variants: e.value, pick: pickVariant(e.value, spec), at: e.at, stale: e.stale };
    } catch {
      return { spec, variants: null, pick: null, at: null, stale: false };
    }
  }

  async function mintOf(symbol, r) {
    if (r.pick) return r.pick.variant.mint;
    if (r.spec.mint) return r.spec.mint;
    const q = r.spec.symbol ?? (r.spec.kind === 'stock' ? symbol + 'x' : symbol);
    try {
      return (await store.get(`jup:mint:${symbol}`, TTL.mint, async () => ({ value: parse.jupiterMint(await jupiter.get(`/tokens/v2/search?query=${encodeURIComponent(q)}`), q, r.spec.kind), tier: 'jupiter' }))).value;
    } catch {
      return null;
    }
  }

  async function cachedMint(symbol) {
    try {
      return (await store.get(`jup:mint:${symbol}`, TTL.mint, async () => {
        throw new parse.BadData('no slot');
      })).value;
    } catch {
      return null;
    }
  }

  async function coingeckoRows(rest, resolved, symbols, only) {
    const ids = [...new Set(Object.values(rest).map((a) => a.cg))].join(',');
    const { data, tier } = await upstream.get(`/simple/price?ids=${ids}&vs_currencies=usd&include_24hr_change=true&include_24hr_vol=true&include_last_updated_at=true`, only);
    const out = {};
    for (const [s, q] of Object.entries(parse.prices(data, rest).prices)) {
      const mint = resolved[symbols.indexOf(s)].pick?.variant.mint ?? null;
      out[s] = { ...q, id: assets[s].asset, mint, variant: null, source: source(tier), liquidity_usd: null, logo: logoPath(mint) };
    }
    return { rows: out, tier };
  }

  async function jupiterRows(rest, resolved, symbols) {
    const mints = {};
    // Mint searches share the Jupiter budget with the price call; one slot is always kept for it and the rest of the searches wait for a later refresh.
    for (const s of Object.keys(rest)) {
      const r = resolved[symbols.indexOf(s)];
      const m = r.pick || r.spec.mint || jupiter.free() > 1 ? await mintOf(s, r) : await cachedMint(s);
      if (m) mints[s] = m;
    }
    if (!Object.keys(mints).length) throw new parse.BadData('no mints');
    const want = [...new Set(Object.values(mints))];
    const q = parse.jupiterTokens(await jupiter.get(`/tokens/v2/search?query=${want.join(',')}`), want, now(), SNAPSHOT_MAX_AGE_MS);
    const out = {};
    for (const [s, mint] of Object.entries(mints)) {
      const t = q[mint], v = resolved[symbols.indexOf(s)].pick?.variant;
      if (!t) continue;
      out[s] = {
        id: assets[s].asset, kind: assets[s].kind, mint, variant: v?.mint === mint ? v.label ?? v.symbol : null, source: 'jupiter',
        price: t.price, change_24h_pct: t.change, volume_24h_usd: t.volume, liquidity_usd: t.liquidity, updated_at: t.updated_at, logo: v?.mint === mint ? logoPath(mint) : null,
      };
    }
    return { rows: out, tier: 'jupiter' };
  }

  async function loadPrices() {
    const symbols = Object.keys(assets);
    const resolved = await pool(symbols, FAN_OUT, resolve);
    const out = {};
    const aged = {};
    let fromTokens = false;
    const mints = resolved.map((r) => r.pick?.variant.mint).filter(Boolean);
    if (mints.length && tokenPrices()) {
      try {
        const snaps = parse.tokensSnapshots(await tokens.post('/assets/market-snapshots', { mints: [...new Set(mints)] }));
        symbols.forEach((s, i) => {
          const v = resolved[i].pick?.variant, q = v && snaps[v.mint];
          if (!q) return;
          const row = {
            id: assets[s].asset, kind: assets[s].kind, mint: v.mint, variant: v.label ?? v.symbol, source: 'tokens',
            price: q.price, change_24h_pct: q.change, volume_24h_usd: q.volume, liquidity_usd: q.liquidity, updated_at: q.updated_at, logo: logoPath(v.mint),
          };
          if (q.updated_at && now() - Date.parse(q.updated_at) <= SNAPSHOT_MAX_AGE_MS) {
            out[s] = row;
            fromTokens = true;
          } else {
            aged[s] = row;
          }
        });
      } catch {}
    }
    let tier = fromTokens ? 'tokens' : null;
    for (const next of [(r) => coingeckoRows(r, resolved, symbols, 'pro'), (r) => jupiterRows(r, resolved, symbols), (r) => coingeckoRows(r, resolved, symbols, 'free')]) {
      const rest = Object.fromEntries(symbols.filter((s) => !out[s]).map((s) => [s, assets[s]]));
      if (!Object.keys(rest).length) break;
      try {
        const { rows, tier: t } = await next(rest);
        Object.assign(out, rows);
        if (Object.keys(rows).length) tier ??= t;
      } catch {}
    }
    for (const [s, row] of Object.entries(aged)) {
      if (out[s]) continue;
      out[s] = row;
      tier ??= 'tokens';
    }
    if (!Object.keys(out).length) throw new parse.BadData('prices empty');
    spotSeen = { at: now(), prices: out };
    return { value: { prices: out, missing: symbols.filter((s) => !out[s]) }, tier };
  }

  async function prices() {
    const e = track(await store.get('prices', TTL.prices, loadPrices), 'prices');
    const rows = e.stale ? Object.fromEntries(Object.entries(e.value.prices).map(([s, q]) => [s, { ...q, source: 'cache' }])) : e.value.prices;
    return json({ as_of: iso(e.at), stale: e.stale, source: source(e.stale ? 'cache' : e.tier), prices: rows, missing: e.value.missing }, 200, { 'cache-control': 'public, max-age=10' });
  }

  async function chart(symbol, range) {
    const a = assets[symbol];
    const r = RANGES[range];
    if (!a) return json({ error: 'unknown symbol' }, 404);
    if (!r) return json({ error: 'range must be one of 1d, 1w, 1m, 1y' }, 400);
    const e = track(await store.get(`chart2:${symbol}:${range}`, r.ttlMs, async () => {
      const { pick } = await resolve(symbol);
      const mint = pick?.variant.mint ?? null;
      if (mint && tokenPrices()) {
        try {
          const to = Math.floor(now() / 1000), from = to - r.days * 86400;
          const c = parse.tokensCandles(await tokens.get(`/assets/${a.asset}/ohlcv?mint=${mint}&interval=${r.interval}&from=${from}&to=${to}`));
          return { value: { mint, interval: r.interval, volume: 'candle', points: parse.downsample(c, MAX_POINTS), candles: c.slice(-MAX_POINTS) }, tier: 'tokens' };
        } catch {}
      }
      const coingecko = async (only) => {
        const { data, tier } = await upstream.get(`/coins/${a.cg}/market_chart?vs_currency=usd&days=${r.days}`, only);
        return { value: { mint, interval: null, volume: 'rolling_24h', points: parse.downsample(parse.series(data), MAX_POINTS), candles: null }, tier };
      };
      try {
        return await coingecko('pro');
      } catch {}
      try {
        return await geckoChart(symbol, r);
      } catch {}
      return coingecko('free');
    }), 'chart');
    const v = e.value;
    return json({
      symbol, id: a.asset, mint: v.mint, range, interval: v.interval, as_of: iso(e.at), stale: e.stale, source: source(e.stale ? 'cache' : e.tier),
      points: v.points.map((p) => [p[0], p[1]]),
      volumes: v.points.map((p) => [p[0], p[2]]),
      volume: v.volume,
      candles: v.candles ? v.candles.map((c) => [c[0], c[3], c[4], c[5], c[1], c[2]]) : null,
    }, 200, { 'cache-control': `public, max-age=${Math.floor(r.ttlMs / 2000)}` });
  }

  async function geckoChart(symbol, r) {
    const mint = await mintOf(symbol, await resolve(symbol));
    if (!mint) throw new parse.BadData('no mint');
    const p = (await store.get(`gt:pool:${mint}`, TTL.pool, async () => ({ value: parse.geckoPool(await gecko.get(`/networks/solana/tokens/${mint}/pools?page=1`), mint), tier: 'geckoterminal' }))).value;
    const c = parse.geckoOhlcv(await gecko.get(`/networks/solana/pools/${p.pool}/ohlcv/${r.gecko}&currency=usd&token=${mint}`), mint);
    const spot = spotSeen && now() - spotSeen.at < SNAPSHOT_MAX_AGE_MS ? spotSeen.prices[symbol]?.price : null;
    if (spot && Math.abs(c[c.length - 1][1] / spot - 1) > MAX_CHART_GAP) throw new parse.BadData('chart away from spot');
    return { value: { mint, interval: r.interval, volume: 'candle', points: parse.downsample(c, MAX_POINTS), candles: c.slice(-MAX_POINTS) }, tier: 'geckoterminal' };
  }

  async function variants(symbol) {
    if (!assets[symbol]) return json({ error: 'unknown symbol' }, 404);
    const r = await resolve(symbol);
    if (!r.variants) return json({ error: 'unavailable' }, 503, { 'retry-after': '30' });
    track({ tier: 'tokens', stale: r.stale });
    return json({
      symbol, id: r.spec.asset, as_of: iso(r.at), stale: r.stale, source: r.stale ? 'cache' : 'tokens',
      picked: r.pick?.variant.mint ?? null, pick: r.pick?.by ?? null,
      variants: r.variants.map((v) => ({
        mint: v.mint, label: v.label, symbol: v.symbol, name: v.name, kind: v.kind, tier: v.tier, liquidity_tier: v.liquidityTier,
        liquidity_usd: v.liquidity, price: v.price, change_24h_pct: v.change, volume_24h_usd: v.volume, advisory: v.advisory,
        picked: v.mint === r.pick?.variant.mint, logo: v.logoURI ? logoPath(v.mint) : null,
      })),
    }, 200, { 'cache-control': 'public, max-age=60' });
  }

  async function risk(symbol) {
    const a = assets[symbol];
    if (!a) return json({ error: 'unknown symbol' }, 404);
    const e = track(await store.get(`risk:${symbol}`, TTL.risk, async () => {
      const { pick } = await resolve(symbol);
      if (!pick) throw new parse.BadData('no variant');
      const r = parse.tokensRisk(await tokens.get(`/assets/${a.asset}/risk-summary?mint=${pick.variant.mint}`));
      return { value: { mint: pick.variant.mint, ...r }, tier: 'tokens' };
    }));
    return json({ symbol, id: a.asset, ...e.value, as_of: iso(e.at), stale: e.stale, source: source(e.stale ? 'cache' : e.tier) }, 200, { 'cache-control': 'public, max-age=60' });
  }

  async function knownVariant(mint) {
    const all = await pool(assetIds, FAN_OUT, async (id) => {
      try {
        return (await variantsOf(id)).value;
      } catch {
        return [];
      }
    });
    return all.flat().find((v) => v.mint === mint) ?? null;
  }

  function image(e) {
    if (!e) return json({ error: 'no logo' }, 404, { 'cache-control': 'public, max-age=600' });
    return new Response(e.bytes, {
      headers: { 'content-type': e.type, 'cache-control': 'public, max-age=86400, stale-while-revalidate=604800', 'x-content-type-options': 'nosniff', ...CORS },
    });
  }

  async function logo(mint) {
    if (!isMint(mint)) return json({ error: 'bad mint' }, 400);
    const v = await knownVariant(mint);
    if (!v) return json({ error: 'no logo' }, 404, { 'cache-control': 'public, max-age=600' });
    return image(await logos.get(`logo:${mint}`, async () => v.logoURI));
  }

  async function assetLogo(symbol) {
    const a = assets[symbol];
    if (!a) return json({ error: 'no logo' }, 404, { 'cache-control': 'public, max-age=600' });
    return image(await logos.get(`logo-asset:${a.asset}`, async () => {
      try {
        return (await store.get(`asset:${a.asset}`, TTL.asset, async () => ({ value: { image: parse.assetImage(await tokens.get(`/assets/${a.asset}`)) }, tier: 'tokens' }))).value.image;
      } catch {
        return null;
      }
    }));
  }

  async function field(key, ttlMs, path, fn) {
    try {
      const e = track(await store.get(key, ttlMs, load(path, fn)));
      return { ...e.value, source: source(e.stale ? 'cache' : e.tier), endpoint: path.split('?')[0], as_of: iso(e.at), stale: e.stale };
    } catch {
      return null;
    }
  }

  async function market() {
    const coins = Object.fromEntries(PERPS.filter((s) => assets[s]).map((s) => [s, assets[s].cg]));
    const btc = assets.BTC?.cg ?? 'bitcoin';
    const [dom, vol, perps] = await Promise.all([
      field('global', TTL.market, '/global', (d) => ({ value_pct: parse.dominance(d).value_pct })),
      field('volatility', TTL.volatility, `/coins/${btc}/market_chart?vs_currency=usd&days=31&interval=daily`, (d) => {
        const closes = parse.series(d).slice(-31).map((p) => p[1]);
        return { value_pct: parse.realizedVolatility(closes), closes: closes.length, low_usd: Math.min(...closes), high_usd: Math.max(...closes), last_usd: closes[closes.length - 1] };
      }),
      field('perps', TTL.market, `/derivatives?coin_ids=${Object.values(coins).join(',')}&contract_type=perpetual&order=open_interest_desc&per_page=250`, (d) => parse.perps(d, coins, now())),
    ]);
    const missing = [];
    if (!dom) missing.push('btc_dominance');
    if (!vol) missing.push('btc_volatility_30d');
    if (!perps) missing.push('perps');
    else missing.push(...perps.missing.map((s) => 'perps.' + s));
    if (!dom && !vol && !perps) return json({ error: 'unavailable' }, 503, { 'retry-after': '30' });
    let p = null;
    if (perps) {
      const { missing: _, ...rest } = perps;
      p = { ...rest, funding: 'open_interest_weighted' };
    }
    return json({ as_of: iso(now()), btc_dominance: dom, btc_volatility_30d: vol, perps: p, missing }, 200, { 'cache-control': 'public, max-age=30' });
  }

  const perpCoins = () => Object.fromEntries(PERPS.filter((s) => assets[s]).map((s) => [s, assets[s].cg]));

  async function sigmaOf(symbol) {
    const cg = assets[symbol].cg;
    return store.get(`odds:ohlc:${symbol}`, TTL.ohlc, async () => {
      const to = Math.floor(now() / 1000), from = to - 30 * 86400;
      let r;
      try {
        r = await upstream.get(`/coins/${cg}/ohlc/range?vs_currency=usd&from=${from}&to=${to}&interval=hourly`);
        r = { candles: parse.ohlc(r.data), tier: r.tier, endpoint: '/coins/{id}/ohlc/range' };
      } catch {
        r = await upstream.get(`/coins/${cg}/ohlc?vs_currency=usd&days=30`);
        r = { candles: parse.ohlc(r.data, 60), tier: r.tier, endpoint: '/coins/{id}/ohlc' };
      }
      const s = odds.dailySigma(odds.closesEvery(r.candles));
      if (!s || s.returns < 60) throw new parse.BadData('sigma');
      return { value: { ...s, endpoint: r.endpoint, first: r.candles[0][0], last: r.candles[r.candles.length - 1][0] }, tier: r.tier };
    });
  }

  async function funding() {
    const coins = perpCoins();
    return store.get('odds:funding', TTL.funding, async () => {
      try {
        const { data, tier } = await upstream.get(`/derivatives/underlyings?coin_ids=${Object.values(coins).join(',')}&underlying_type=coin`);
        return { value: { markets: parse.underlyings(data, coins), endpoint: '/derivatives/underlyings' }, tier };
      } catch {
        const { data, tier } = await upstream.get(`/derivatives?coin_ids=${Object.values(coins).join(',')}&contract_type=perpetual&order=open_interest_desc&per_page=250`);
        return { value: { markets: parse.perps(data, coins, now()).markets, endpoint: '/derivatives' }, tier };
      }
    });
  }

  async function spot() {
    const sub = Object.fromEntries(PERPS.filter((s) => assets[s]).map((s) => [s, assets[s]]));
    return store.get('odds:spot', TTL.spot, async () => {
      const { data, tier } = await upstream.get(`/simple/price?ids=${Object.values(sub).map((a) => a.cg).join(',')}&vs_currencies=usd&include_24hr_change=true&include_24hr_vol=true&include_last_updated_at=true`);
      return { value: parse.prices(data, sub).prices, tier };
    });
  }

  const settle = (p) => p.then((e) => track(e), () => null);

  async function oddsData(leverages = odds.LEVERAGES) {
    const symbols = PERPS.filter((s) => assets[s]);
    const [px, fund, ...sig] = await Promise.all([settle(spot()), settle(funding()), ...symbols.map((s) => settle(sigmaOf(s)))]);
    const out = {}, missing = [];
    symbols.forEach((s, i) => {
      const f = fund?.value.markets[s] ?? null, sg = sig[i]?.value ?? null;
      const price = px?.value[s]?.price ?? f?.price ?? null;
      if (!price || !sg) return void missing.push(s);
      const funding8h = f?.funding_rate_pct ?? 0;
      out[s] = {
        id: assets[s].cg,
        price,
        price_source: px?.value[s] ? { endpoint: '/simple/price', as_of: iso(px.at), stale: px.stale } : { endpoint: fund.value.endpoint, as_of: iso(fund.at), stale: fund.stale },
        sigma_daily: prec(sg.sigma, 6),
        volatility_30d_annual_pct: prec(sg.sigma * Math.sqrt(365) * 100, 6),
        sigma: { window_days: 30, step_hours: 4, returns: sg.returns, endpoint: sg.endpoint, as_of: iso(sig[i].at), stale: sig[i].stale },
        funding_8h_pct: f ? prec(funding8h, 6) : null,
        funding_day_pct: f ? prec(funding8h * odds.FUNDINGS_PER_DAY, 6) : null,
        open_interest_usd: f?.open_interest_usd ?? null,
        funding: f ? { weighting: 'open_interest', endpoint: fund.value.endpoint, as_of: iso(fund.at), stale: fund.stale } : null,
        odds: Object.fromEntries(Object.entries(odds.table({ price, sigma: sg.sigma, funding8hPct: funding8h, leverages })).map(([l, x]) => [l, { long: shapeOdds(x.long), short: shapeOdds(x.short) }])),
        raw: { sigma: sg.sigma, funding8h },
      };
    });
    return { assets: out, missing };
  }

  function positionQuery(url) {
    const q = url.searchParams;
    if (!q.has('liq') && !q.has('side') && !q.has('asset')) return { none: true };
    const asset = (q.get('asset') ?? '').toUpperCase(), side = q.get('side'), liq = Number(q.get('liq'));
    const notional = q.has('notional') ? Number(q.get('notional')) : null;
    if (!PERPS.includes(asset) || !odds.SIDES.includes(side) || !(liq > 0) || !Number.isFinite(liq) || (notional !== null && !(notional > 0 && Number.isFinite(notional)))) return { error: true };
    return { asset, side, liq, notional };
  }

  async function oddsRoute(url) {
    const pos = positionQuery(url);
    const levs = url.searchParams.has('leverage') ? [...new Set(url.searchParams.get('leverage').split(',').map(Number))] : odds.LEVERAGES;
    if (!levs.length || levs.length > 8 || levs.some((l) => !Number.isInteger(l) || l < 2 || l > 50)) return json({ error: 'leverage is a comma list of up to 8 whole numbers from 2 to 50' }, 400);
    if (pos.error) return json({ error: 'position needs asset (BTC, ETH or SOL), side (long or short) and liq > 0; notional is optional' }, 400);
    const d = await oddsData(levs);
    if (!Object.keys(d.assets).length) return json({ error: 'unavailable' }, 503, { 'retry-after': '30' });
    let position = null;
    if (!pos.none) {
      const a = d.assets[pos.asset];
      if (!a) return json({ error: 'unavailable' }, 503, { 'retry-after': '30' });
      const o = odds.oddsFor({ price: a.price, liq: pos.liq, side: pos.side, sigma: a.raw.sigma, funding8hPct: a.raw.funding8h });
      position = { asset: pos.asset, side: pos.side, price: a.price, ...shapeOdds(o), funding_day_usd: pos.notional && a.funding_8h_pct !== null ? Number(odds.fundingPerDayUsd(pos.notional, a.raw.funding8h, pos.side).toFixed(4)) : null };
    }
    return json({
      as_of: iso(now()),
      horizon_hours: 24 * odds.HORIZON_DAYS,
      maintenance_margin: odds.MAINTENANCE,
      thresholds: { red_number: odds.RED_NUMBER, red_island: odds.RED_ISLAND },
      leverages: levs,
      assets: Object.fromEntries(Object.entries(d.assets).map(([k, { raw, ...v }]) => [k, v])),
      position,
      missing: d.missing,
    }, 200, { 'cache-control': 'public, max-age=15' });
  }

  async function stockMints() {
    const stocks = Object.entries(assets).filter(([, a]) => a.kind === 'stock');
    return store.get('flow:stocks', TTL.flowStocks, async () => {
      const out = {};
      let tier = null;
      for (const [sym, a] of stocks) {
        try {
          const r = await upstream.get(`/coins/${a.cg}?localization=false&tickers=false&market_data=false&community_data=false&developer_data=false&sparkline=false`);
          const m = r.data?.detail_platforms?.solana?.contract_address ?? r.data?.platforms?.solana;
          if (isMint(m)) out[m] = sym + 'x';
          tier ??= r.tier;
        } catch {}
      }
      if (!Object.keys(out).length) throw new parse.BadData('stock mints');
      return { value: out, tier };
    });
  }

  async function flowData() {
    return store.get('flow', TTL.flow, async () => {
      const stocks = await stockMints().then((e) => e.value, () => ({}));
      const [top, sp] = await Promise.all([
        store.get('flow:top', TTL.flowTop, async () => {
          const pages = await Promise.all([1, 2, 3].map((p) => upstream.get(`/onchain/networks/solana/pools?sort=h24_volume_usd_desc&page=${p}`)));
          return { value: pages.flatMap((x) => flowm.poolAddresses(x.data)), tier: pages[0].tier };
        }).then((e) => e.value, () => []),
        Object.keys(stocks).length
          ? store.get('flow:stockpools', TTL.flowStockPools, async () => {
              const r = await upstream.get(`/onchain/networks/solana/tokens/multi/${Object.keys(stocks).join(',')}?include=top_pools`);
              return { value: flowm.topPoolsOf(r.data), tier: r.tier };
            }).then((e) => e.value, () => [])
          : [],
      ]);
      const addrs = [...new Set([...sp, ...top])].slice(0, 100);
      if (!addrs.length) throw new parse.BadData('no pools');
      const chunks = [];
      for (let i = 0; i < addrs.length; i += 50) chunks.push(addrs.slice(i, i + 50));
      const res = await Promise.all(chunks.map((c) => upstream.get(`/onchain/networks/solana/pools/multi/${c.join(',')}?include=base_token&include_volume_breakdown=true`)));
      const rows = flowm.tokens(res.flatMap((r) => flowm.pools(r.data)), { stocks: new Map(Object.entries(stocks)) });
      if (!rows.length) throw new parse.BadData('flow empty');
      return { value: { rows, pools: addrs.length }, tier: res[0].tier };
    });
  }

  const flowRow = (r) => ({
    mint: r.mint, symbol: r.symbol, name: r.name, kind: r.kind, price_usd: r.price_usd, pools: r.pools, reserve_usd: Math.round(r.reserve_usd), spike: r.spike,
    net_usd: Object.fromEntries(flowm.WINDOWS.map((w) => [w, Math.round(r.net[w])])),
    buy_usd: Object.fromEntries(flowm.WINDOWS.map((w) => [w, Math.round(r.windows[w].buy)])),
    sell_usd: Object.fromEntries(flowm.WINDOWS.map((w) => [w, Math.round(r.windows[w].sell)])),
  });

  async function flowRoute(url) {
    const spikeUsd = url.searchParams.has('spike_usd') ? Number(url.searchParams.get('spike_usd')) : flowm.SPIKE_USD;
    if (!flowm.SPIKE_CHOICES.includes(spikeUsd)) return json({ error: `spike_usd is one of ${flowm.SPIKE_CHOICES.join(', ')}` }, 400);
    const e = track(await flowData());
    const r = flowm.rank(e.value.rows.map((x) => ({ ...x, spike: flowm.spike(x.windows.m15, x.windows.h1, spikeUsd) })));
    return json({
      network: 'solana', as_of: iso(e.at), stale: e.stale, source: source(e.stale ? 'cache' : e.tier), endpoint: '/onchain/networks/solana/pools/multi',
      ranked_by: 'net_usd.h1', pools: e.value.pools, net_h1_usd: Math.round(r.net_h1_usd),
      spike_rule: { window: 'm15', min_net_usd: spikeUsd, min_share_of_h1_net: flowm.SPIKE_OF_H1 },
      inflows: r.inflows.map(flowRow), outflows: r.outflows.map(flowRow), stocks: r.stocks.map(flowRow), spikes: r.spikes.map(flowRow),
    }, 200, { 'cache-control': 'public, max-age=30' });
  }

  const oiSeries = new Map();

  async function oiSnapshot(sym, t, oi) {
    const key = `crowding:oi:${sym}`;
    const read = async () => {
      try {
        return kv ? JSON.parse((await kv.get(key)) ?? '[]') : [];
      } catch {
        return [];
      }
    };
    let r = crowd.addSnapshot(oiSeries.get(key) ?? (await read()), t, oi);
    // Another isolate may have written this hour already; read KV again before writing.
    if (r.changed && kv && oiSeries.has(key)) r = crowd.addSnapshot(await read(), t, oi);
    oiSeries.set(key, r.series);
    if (r.changed && kv) {
      try {
        await kv.put(key, JSON.stringify(r.series));
      } catch {}
    }
    return r.series;
  }

  async function crowdingRoute() {
    const e = track(await funding());
    if (e.value.endpoint !== '/derivatives/underlyings') return json({ error: 'unavailable' }, 503, { 'retry-after': '60' });
    const out = {}, missing = [];
    for (const s of PERPS.filter((x) => assets[x])) {
      const m = e.value.markets[s];
      if (!m) {
        missing.push(s);
        continue;
      }
      const series = await oiSnapshot(s, e.at, m.open_interest_usd);
      const snap = crowd.changeFrom(series, e.at, m.open_interest_usd);
      const oi24 = m.open_interest_change_24h_pct ?? snap;
      out[s] = {
        id: assets[s].cg,
        ...crowd.classify({ oiChange24hPct: oi24, funding8hPct: m.funding_rate_pct, priceChange24hPct: m.price_change_24h_pct }),
        funding_8h_pct: prec(m.funding_rate_pct, 6),
        open_interest_usd: Math.round(m.open_interest_usd),
        oi_change_1h_pct: prec(m.open_interest_change_1h_pct, 6),
        oi_change_24h_pct: prec(oi24, 6),
        oi_change_24h_pct_snapshots: prec(snap, 6),
        price_change_24h_pct: prec(m.price_change_24h_pct, 6),
      };
    }
    if (!Object.keys(out).length) return json({ error: 'unavailable' }, 503, { 'retry-after': '60' });
    return json({
      as_of: iso(e.at), stale: e.stale, source: source(e.stale ? 'cache' : e.tier), endpoint: '/derivatives/underlyings',
      rule: { oi_full_pct: crowd.OI_FULL_PCT, funding_full_pct: crowd.FUNDING_FULL_PCT, leverage_led_from: crowd.LEVERAGE_LED },
      assets: out, missing,
    }, 200, { 'cache-control': 'public, max-age=30' });
  }

  async function moodRoute() {
    const [now_, chart] = await Promise.all([
      field('mood:now', TTL.mood, '/global', (d) => parse.moodNow(d)),
      field('mood:30d', TTL.moodChart, '/global/fear_and_greed_chart?days=30', (d) => ({ days: parse.moodChart(d) })),
    ]);
    if (!now_ && !chart) return json({ error: 'unavailable' }, 503, { 'retry-after': '60' });
    const missing = [];
    if (!now_) missing.push('current');
    if (!chart) missing.push('days');
    return json({ as_of: iso(now()), current: now_, days: chart, missing }, 200, { 'cache-control': 'public, max-age=60' });
  }

  async function pulse() {
    const fng = async () => {
      const m = await field('mood:now', TTL.mood, '/global', (d) => parse.moodNow(d));
      if (!m) return null;
      const label = m.sentiment.replace('_', ' ');
      return { ...m, label: label[0].toUpperCase() + label.slice(1) };
    };
    const [glob, mood, trend, px] = await Promise.all([
      field('global2', TTL.market, '/global', parse.globalMarket),
      fng(),
      field('trending:solana', TTL.market, '/onchain/networks/solana/trending_pools?page=1', (d) => parse.trendingPools(d)),
      store.get('prices', TTL.prices, loadPrices).catch(() => null),
    ]);
    const rows = px ? Object.entries(px.value.prices) : [];
    const move = ([s, q]) => ({ symbol: s, kind: q.kind, price: q.price, change_24h_pct: q.change_24h_pct, logo: q.logo });
    const movers = rows.filter(([, q]) => q.kind !== 'stable').sort((a, b) => Math.abs(b[1].change_24h_pct) - Math.abs(a[1].change_24h_pct)).slice(0, 5).map(move);
    const stocks = rows.filter(([, q]) => q.kind === 'stock').sort((a, b) => b[1].change_24h_pct - a[1].change_24h_pct).map(move);
    const missing = [];
    if (!glob) missing.push('global');
    if (!mood) missing.push('fear_greed');
    if (!trend) missing.push('trending_solana');
    if (!px) missing.push('movers', 'stocks');
    if (!glob && !mood && !trend && !px) return json({ error: 'unavailable' }, 503, { 'retry-after': '30' });
    return json({ as_of: iso(now()), global: glob, fear_greed: mood, trending_solana: trend, movers, stocks, missing }, 200, { 'cache-control': 'public, max-age=30' });
  }

  async function health() {
    const pro = proState(env, upstream.state, now());
    const ages = await store.ages(['prices', 'global', 'volatility', 'perps', 'odds:spot', 'odds:funding', ...PERPS.map((s) => `odds:ohlc:${s}`), 'flow', ...assetIds.map((a) => `variants:${a}`)]);
    const t = tokens.health();
    const status = lastServed === 'cache' || t.rate_limited_streak > 0 ? 'degraded' : 'ok';
    return json({
      status,
      version: pkg.version,
      upstream: lastServed ?? (tokens.usable() ? 'tokens' : pro.usable ? 'pro' : 'jupiter'),
      served,
      tokens: t,
      jupiter: { keyed: jupKey, ...jupiter.health() },
      geckoterminal: gecko.health(),
      pro_key: {
        configured: pro.configured,
        expires: pro.expires,
        expired: pro.expired,
        paused_after_rejection: pro.rejected,
        after_expiry: 'prices from Jupiter and charts from GeckoTerminal, then the CoinGecko public API, then last good cached values',
      },
      cache_age_s: ages,
      time: iso(now()),
    }, 200, { 'cache-control': 'no-store' });
  }

  async function handle(request) {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
    if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
    const url = new URL(request.url);
    const ip = request.headers.get('cf-connecting-ip') ?? 'unknown';
    const gate = await limiter.check(ip);
    if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
    const sym = (re) => url.pathname.match(re)?.[1]?.toUpperCase();
    try {
      if (url.pathname === '/health') return await health();
      if (url.pathname === '/v1/prices') return await prices();
      if (url.pathname === '/v1/market') return await market();
      if (url.pathname === '/v1/pulse') return await pulse();
      if (url.pathname === '/v1/odds') return await oddsRoute(url);
      if (url.pathname === '/v1/flow') return await flowRoute(url);
      if (url.pathname === '/v1/crowding') return await crowdingRoute();
      if (url.pathname === '/v1/mood') return await moodRoute();
      let s;
      if ((s = sym(/^\/v1\/chart\/([A-Za-z0-9]{1,12})$/))) return await chart(s, url.searchParams.get('range') ?? '1d');
      if ((s = sym(/^\/v1\/variants\/([A-Za-z0-9]{1,12})$/))) return await variants(s);
      if ((s = sym(/^\/v1\/risk\/([A-Za-z0-9]{1,12})$/))) return await risk(s);
      if ((s = sym(/^\/v1\/logo\/asset\/([A-Za-z0-9]{1,12})$/))) return await assetLogo(s);
      const m = url.pathname.match(/^\/v1\/logo\/([1-9A-HJ-NP-Za-km-z]{32,44})$/);
      if (m) return await logo(m[1]);
      return json({ error: 'not found' }, 404);
    } catch (e) {
      console.warn(`handler ${url.pathname} ${e?.name ?? 'error'} ${e?.message ?? ''}`.slice(0, 200));
      return json({ error: 'unavailable' }, 503, { 'retry-after': '15' });
    }
  }

  return { handle };
}
