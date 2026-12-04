const BASE = 'https://api.world.xyz';
const TIMEOUT_MS = 8000;
const ENTRIES = 800;
const SERIES_TTL_MS = 10 * 60 * 1000;
const SERIES_RETRY_MS = 30 * 1000;
const TTL = { list: 20_000, market: 20_000, book: 2_000, history: 60_000, wallet: 10_000, taxonomy: 10 * 60_000 };
const B58 = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
const TICKER = /^[A-Z0-9][A-Z0-9._-]{0,79}$/;
const SLUG = /^[a-z0-9-]{1,40}$/;
const STATUSES = new Set(['initialized', 'active', 'determined', 'finalized']);
const IMAGE = /^\/img\/((?:[a-z0-9_-]{1,64}\/){0,4}[a-z0-9_.-]{1,96}\.(?:png|jpg|jpeg|webp))$/;
const IMAGE_MAX = 4 * 1024 * 1024;
const IMAGE_TTL_S = 24 * 60 * 60;
const DROP = ['rulesPrimary', 'rulesSecondary', 'metadata', 'settlementSources'];
export const WORLD_BLOCKED_DEFAULT =
  'US,UM,PR,GU,VI,AS,MP,AU,BY,BE,BI,CF,CU,CD,ET,FR,DE,IR,IQ,IT,JP,LB,LY,MM,NL,NI,KP,PL,RU,SG,SO,SS,SD,SY,TW,TH,GB,VE,YE,ZW';
const WORDS_DEFAULT = 'war,wars,warfare,ceasefire,invasion,invade,military,missile,missiles,airstrike,airstrikes,troops,hostage,hostages,coup';

const int = (v, lo, hi) => (/^\d{1,12}$/.test(v ?? '') && Number(v) >= lo && Number(v) <= hi ? v : null);
const bool = (v) => (v === 'true' || v === 'false' ? v : null);
const oneOf = (set) => (v) => (set.includes(v) ? v : null);
const status = (v) => (STATUSES.has(v) ? v : null);
const slugs = (v) => (typeof v === 'string' && v.split(',').length <= 8 && v.split(',').every((s) => SLUG.test(s)) ? v : null);
const ticker = (v) => (TICKER.test(v ?? '') ? v : null);
const wallet = (v) => (B58.test(v ?? '') ? v : null);
const text = (v) => (typeof v === 'string' && v.trim().length >= 1 && v.length <= 80 && !/[\u0000-\u001f]/.test(v) ? v : null);
const ts = (v) => int(v, 0, 9_999_999_999);

const LIST = {
  limit: (v) => int(v, 1, 100),
  cursor: (v) => int(v, 0, 1_000_000),
};

export const ROUTES = [
  { path: /^\/events$/, up: () => '/api/v1/events', ttl: 'list', cost: 2, kind: 'events',
    query: { ...LIST, status, category: slugs, tags: slugs, seriesTicker: ticker, sortBy: oneOf(['strikeDate', 'volume', 'volume24h', 'openInterest']), sortOrder: oneOf(['asc', 'desc']) },
    fixed: { withNestedMarkets: 'true' } },
  { path: /^\/markets$/, up: () => '/api/v1/markets', ttl: 'list', cost: 2, kind: 'markets',
    query: { ...LIST, status, eventTicker: ticker, sortBy: oneOf(['closeTime']), sortOrder: oneOf(['asc', 'desc']) } },
  { path: /^\/event\/([A-Z0-9._-]{1,80})$/, up: (m) => `/api/v1/event/${m[1]}`, ttl: 'market', cost: 1, kind: 'event', key: (m) => m[1], fixed: { withNestedMarkets: 'true' } },
  { path: /^\/market\/([A-Z0-9._-]{1,80})$/, up: (m) => `/api/v1/market/${m[1]}`, ttl: 'market', cost: 1, kind: 'market', key: (m) => m[1] },
  { path: /^\/market\/([A-Z0-9._-]{1,80})\/orderbook$/, up: (m) => `/api/v1/market/${m[1]}/orderbook`, ttl: 'book', cost: 1, kind: 'ticker', key: (m) => m[1] },
  { path: /^\/market\/([A-Z0-9._-]{1,80})\/percentage-history$/, up: (m) => `/api/v1/market/${m[1]}/percentage-history`, ttl: 'history', cost: 1, kind: 'ticker', key: (m) => m[1],
    query: { startTs: ts, endTs: ts, resolution: (v) => int(v, 60, 86_400) }, required: ['startTs', 'endTs'] },
  { path: /^\/market\/([A-Z0-9._-]{1,80})\/candlesticks$/, up: (m) => `/api/v1/market/${m[1]}/candlesticks`, ttl: 'history', cost: 1, kind: 'ticker', key: (m) => m[1],
    query: { startTs: ts, endTs: ts, periodInterval: oneOf(['1', '60', '1440']) }, required: ['startTs', 'endTs'] },
  { path: /^\/positions$/, up: () => '/api/v1/positions', ttl: 'wallet', cost: 2, kind: 'positions', query: { wallet }, required: ['wallet'] },
  { path: /^\/activity$/, up: () => '/api/v1/activity', ttl: 'wallet', cost: 2, kind: 'activity', query: { wallet, limit: (v) => int(v, 1, 50), cursor: (v) => (/^[A-Za-z0-9_=-]{1,200}$/.test(v ?? '') ? v : null) }, required: ['wallet'] },
  { path: /^\/categories$/, up: () => '/api/v1/categories', ttl: 'taxonomy', cost: 1, kind: 'categories', query: { status } },
  { path: /^\/tags$/, up: () => '/api/v1/tags', ttl: 'taxonomy', cost: 1, kind: 'tags', query: { status } },
  { path: /^\/search$/, up: () => '/api/v1/search', ttl: 'list', cost: 2, kind: 'events', query: { q: text, limit: (v) => int(v, 1, 50), cursor: LIST.cursor, status }, required: ['q'],
    fixed: { withNestedMarkets: 'true' } },
];

export const seriesOf = (t) => (typeof t === 'string' ? t.split('-')[0] : '');

export function worldSettings(env) {
  const v = (n) => String(env?.[n] ?? '').trim();
  const list = (n, d) => new Set((v(n) || d).split(',').map((s) => s.trim()).filter(Boolean));
  const program = v('WORLD_PROGRAM'), authority = v('WORLD_AUTHORITY'), mint = v('WORLD_SETTLEMENT_MINT');
  return {
    key: v('WORLD_API_KEY'),
    base: /^https:\/\/[a-z0-9.-]+$/.test(v('WORLD_API_URL')) ? v('WORLD_API_URL') : BASE,
    images: /^[a-z0-9.-]+$/.test(v('WORLD_IMAGE_HOST')) ? v('WORLD_IMAGE_HOST') : 'm.world.xyz',
    chain: B58.test(program) && B58.test(authority) && B58.test(mint) ? { program, authority, settlement_mint: mint } : null,
    countries: new Set([...list('WORLD_BLOCKED_COUNTRIES', WORLD_BLOCKED_DEFAULT)].map((c) => c.toUpperCase())),
    categories: list('WORLD_BLOCKED_CATEGORIES', 'politics'),
    words: [...list('WORLD_BLOCKED_WORDS', WORDS_DEFAULT)].map((w) => w.toLowerCase()),
  };
}

export const worldBlocked = (settings, country) => !country || settings.countries.has(String(country).toUpperCase());

export function createWorld({ env, fetchImpl, now, limiter, json }) {
  const s = worldSettings(env);
  const cache = new Map();
  let series = null;
  let seriesAt = 0;
  let seriesTried = 0;

  const wordy = (...texts) => {
    const words = texts.filter((t) => typeof t === 'string').join(' ').toLowerCase().split(/[^a-z0-9]+/);
    return s.words.some((w) => words.includes(w));
  };

  async function upstream(path) {
    try {
      const res = await fetchImpl(s.base + path, { headers: { 'x-api-key': s.key, accept: 'application/json' }, signal: AbortSignal.timeout(TIMEOUT_MS) });
      if (res.status === 404) return { status: 404 };
      if (res.status === 400) return { status: 400 };
      if (!res.ok) {
        console.warn(`world ${res.status} ${path.split('?')[0].slice(0, 40)}`);
        return null;
      }
      const data = await res.json();
      return data && typeof data === 'object' ? { status: 200, data } : null;
    } catch (e) {
      console.warn(`world ${e?.name ?? 'error'} ${path.split('?')[0].slice(0, 40)}`);
      return null;
    }
  }

  async function allowedSeries() {
    const fresh = series && now() - seriesAt < SERIES_TTL_MS;
    if (fresh || now() - seriesTried < SERIES_RETRY_MS) return series;
    seriesTried = now();
    const r = await upstream('/api/v1/series');
    const list = Array.isArray(r?.data?.series) ? r.data.series : Array.isArray(r?.data) ? r.data : null;
    if (r?.status === 200 && list) {
      series = new Set(list.filter((x) => typeof x?.ticker === 'string' && !s.categories.has(x.category ?? '') && !wordy(x.title)).map((x) => x.ticker));
      seriesAt = now();
    }
    return series;
  }

  const allowed = (ok, t) => ok.has(seriesOf(t));

  function trimMarket(m) {
    if (!m || typeof m !== 'object') return m;
    const out = { ...m };
    for (const k of DROP) delete out[k];
    return out;
  }

  function cleanEvent(ok, e, trim) {
    if (!e || typeof e !== 'object' || s.categories.has(e.category ?? '') || !allowed(ok, e.ticker) || wordy(e.title, e.subtitle)) return null;
    const markets = Array.isArray(e.markets) ? e.markets.filter((m) => !wordy(m?.title, m?.subtitle)).map((m) => (trim ? trimMarket(m) : m)) : e.markets;
    return { ...e, markets };
  }

  function filter(kind, ok, data) {
    switch (kind) {
      case 'events': {
        const events = (Array.isArray(data.events) ? data.events : []).map((e) => cleanEvent(ok, e, true)).filter(Boolean);
        return { ...data, events };
      }
      case 'markets': {
        const markets = (Array.isArray(data.markets) ? data.markets : []).filter((m) => allowed(ok, m?.eventTicker) && !wordy(m?.title, m?.subtitle)).map(trimMarket);
        return { ...data, markets };
      }
      case 'event': return cleanEvent(ok, data, false);
      case 'market': return allowed(ok, data.eventTicker) && !wordy(data.title, data.subtitle) ? data : null;
      case 'ticker': return data;
      case 'positions': return { ...data, positions: (Array.isArray(data.positions) ? data.positions : []).filter((p) => allowed(ok, p?.eventTicker) && !wordy(p?.marketTitle)) };
      case 'activity': {
        const rows = Object.entries(data).find(([, v]) => Array.isArray(v));
        if (!rows) return data;
        return { ...data, [rows[0]]: rows[1].filter((r) => allowed(ok, r?.eventTicker ?? r?.marketTicker)) };
      }
      case 'categories': {
        const c = data.categories && typeof data.categories === 'object' ? data.categories : {};
        return { ...data, categories: Object.fromEntries(Object.entries(c).filter(([k]) => !s.categories.has(k))) };
      }
      case 'tags': return { ...data, tags: (Array.isArray(data.tags) ? data.tags : []).filter((t) => !s.categories.has(t?.category ?? '')) };
      default: return null;
    }
  }

  function cached(key) {
    const e = cache.get(key);
    if (!e) return null;
    if (now() >= e.until) {
      cache.delete(key);
      return null;
    }
    return e;
  }

  function put(key, value, ttl) {
    if (cache.size >= ENTRIES) {
      for (const [k, e] of cache) if (now() >= e.until) cache.delete(k);
      if (cache.size >= ENTRIES) cache.clear();
    }
    cache.set(key, { value, until: now() + ttl });
  }

  async function image(path) {
    if (path.split('/').some((p) => p.startsWith('.'))) return json({ error: 'not found' }, 404);
    try {
      const res = await fetchImpl(`https://${s.images}/${path}`, { headers: { accept: 'image/*' }, signal: AbortSignal.timeout(TIMEOUT_MS), cf: { cacheTtl: IMAGE_TTL_S, cacheEverything: true } });
      const type = res.headers.get('content-type') ?? '';
      if (res.status === 404) return json({ error: 'not found' }, 404);
      if (!res.ok || !/^image\/(png|jpeg|webp)$/.test(type) || Number(res.headers.get('content-length')) > IMAGE_MAX) return json({ error: 'upstream' }, 502);
      const body = await res.arrayBuffer();
      if (body.byteLength > IMAGE_MAX) return json({ error: 'upstream' }, 502);
      return new Response(body, { status: 200, headers: { 'content-type': type, 'cache-control': `public, max-age=${IMAGE_TTL_S}` } });
    } catch (e) {
      console.warn(`world image ${e?.name ?? 'error'}`);
      return json({ error: 'upstream' }, 502);
    }
  }

  async function handle(request, sub, country) {
    if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
    const img = sub.match(IMAGE);
    if (img) {
      const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
      if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
      if (worldBlocked(s, country)) return json({ error: 'region' }, 451, { 'cache-control': 'private, no-store' });
      return image(img[1]);
    }
    const route = ROUTES.find((r) => r.path.test(sub));
    if (!route) return json({ error: 'not found' }, 404);
    const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown', route.cost);
    if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
    if (worldBlocked(s, country)) return json({ error: 'region' }, 451, { 'cache-control': 'private, no-store' });
    if (!s.key) return json({ error: 'unavailable' }, 503);

    const match = sub.match(route.path);
    const url = new URL(request.url);
    const out = new URLSearchParams();
    for (const [k] of url.searchParams) if (!route.query?.[k]) return json({ error: `bad ${k.slice(0, 20)}` }, 400);
    for (const [k, check] of Object.entries(route.query ?? {})) {
      const raw = url.searchParams.get(k);
      if (raw === null) continue;
      const v = check(raw);
      if (v === null) return json({ error: `bad ${k}` }, 400);
      out.set(k, v);
    }
    for (const k of route.required ?? []) if (!out.has(k)) return json({ error: `bad ${k}` }, 400);
    if (route.query?.category && out.has('category') && out.get('category').split(',').some((c) => s.categories.has(c))) {
      return json({ events: [], cursor: null }, 200, { 'cache-control': `private, max-age=${TTL.list / 1000}` });
    }
    for (const [k, v] of Object.entries(route.fixed ?? {})) out.set(k, v);

    const ok = await allowedSeries();
    if (!ok) return json({ error: 'unavailable' }, 503);
    if (route.key && !allowed(ok, route.key(match))) return json({ error: 'not found' }, 404);

    const qs = [...out].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
    const path = route.up(match) + (qs ? `?${qs}` : '');
    const ttl = TTL[route.ttl];
    const vis = route.ttl === 'wallet' ? 'private' : 'public';
    const hit = cached(path);
    if (hit) return json(hit.value, 200, { 'cache-control': `${vis}, max-age=${Math.max(1, Math.floor((hit.until - now()) / 1000))}` });
    const r = await upstream(path);
    if (!r) return json({ error: 'upstream' }, 502);
    if (r.status === 404) return json({ error: 'not found' }, 404);
    if (r.status === 400) return json({ error: 'bad request' }, 400);
    const value = filter(route.kind, ok, r.data);
    if (!value) return json({ error: 'not found' }, 404);
    put(path, value, ttl);
    return json(value, 200, { 'cache-control': `${vis}, max-age=${Math.max(1, Math.floor(ttl / 1000))}` });
  }

  function config(country) {
    return s.chain ? { ...s.chain, blocked: worldBlocked(s, country) } : null;
  }

  return { handle, config };
}
