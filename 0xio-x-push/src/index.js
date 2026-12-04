import { deadToken, makeApns } from './apns.js';
import * as chain from './chain.js';
import * as d from './decide.js';
import { jwksCache, verifyPrivyToken } from './jwt.js';
import * as live from './live.js';
import pkg from '../package.json' with { type: 'json' };
import { LEVERAGES, SIDES } from './odds.js';

const MAX_BODY = 8192;
const MAX_KEEPER_PER_USER = 10;
const RPC_KEYS = 100;
const MAX_POSITIONS_PER_USER = 20;
const MAX_TRIGGERS_PER_USER = 20;
const RPC_CALLS = 3;
const RATE_TTL_S = 10 * 60;
const TRIGGER_TTL_S = 30 * 86400;
const WORLD_READS = 3;
const FAN_OUT = 6;
const SUBREQUESTS = 50;
const SUBREQUEST_MARGIN = 4;
const HEADERS = { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' };
const reply = (body, code = 200, extra) => new Response(JSON.stringify(body), { status: code, headers: extra ? { ...HEADERS, ...extra } : HEADERS });

const SOLANA = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
const DEVICE = /^[A-Za-z0-9-]{8,64}$/;
const TOKEN = /^[0-9a-fA-F]{32,256}$/;
const POSITION = /^[A-Za-z0-9:_.-]{1,128}$/;
const TICKER = /^[A-Z0-9][A-Z0-9._-]{0,79}$/;
const COUNTRY = /^[A-Z]{2}$/;
const SOLANA_NET = { 'solana-mainnet': 'mainnet', 'solana-devnet': 'devnet' };
const BUNDLE = /^[A-Za-z0-9.-]{1,100}$/;
const SYMBOL = /^[A-Za-z0-9.-]{1,16}$/;
const ENVS = ['sandbox', 'production'];
const pos = (v) => typeof v === 'number' && Number.isFinite(v) && v > 0;
const list = (s) => String(s ?? '').split(',').map((x) => x.trim()).filter(Boolean);

export function clean(body, env) {
  if (!body || typeof body !== 'object') return null;
  const bundles = list(env.BUNDLES), networks = list(env.NETWORKS);
  const base = { device: body.device, bundle: body.bundle, env: body.env };
  if (!DEVICE.test(base.device ?? '') || !BUNDLE.test(base.bundle ?? '') || !bundles.includes(base.bundle) || !ENVS.includes(base.env)) return null;
  const tok = (v) => (v === undefined || v === null ? null : TOKEN.test(v) ? v.toLowerCase() : false);
  if (body.kind === 'position') {
    const a = tok(body.activity_token), s = tok(body.start_token);
    const title = typeof body.title === 'string' ? body.title.replace(/[\p{Cc}\p{Cf}]/gu, '').trim().slice(0, 40) : '';
    if (a === false || s === false || (!a && !s) || !title) return null;
    if (!networks.includes(body.network) || !SOLANA.test(body.address ?? '') || !POSITION.test(body.position ?? '')) return null;
    if (!d.ASSETS.includes(body.asset) || !SIDES.includes(body.side) || !pos(body.leverage) || body.leverage > 1000 || !pos(body.entry) || !pos(body.liq) || !pos(body.notional)) return null;
    return { kind: 'position', ...base, network: body.network, address: body.address, position: body.position, asset: body.asset, side: body.side, leverage: body.leverage, entry: body.entry, liq: body.liq, notional: body.notional, title, activity_token: a, start_token: s };
  }
  const scoped = networks.includes(body.network) && SOLANA.test(body.address ?? '');
  const text = (v, n) => (typeof v === 'string' ? v.replace(/[\p{Cc}\p{Cf}]/gu, '').trim().slice(0, n) : '');
  const num = (v, lo, hi) => typeof v === 'number' && Number.isFinite(v) && v >= lo && v <= hi;
  if (body.kind === 'alerts') {
    const a = tok(body.alert_token);
    if (!scoped || !a || !body.levels || typeof body.levels !== 'object') return null;
    const q = Array.isArray(body.quiet) && body.quiet.length === 2 && body.quiet.every((m) => Number.isInteger(m) && m >= 0 && m < 1440) ? body.quiet : null;
    const tz = Number.isInteger(body.tz) && Math.abs(body.tz) <= 840 ? body.tz : 0;
    return { kind: 'alerts', ...base, network: body.network, address: body.address, alert_token: a, levels: live.levels(body.levels), amounts: body.amounts === true, quiet: q, tz };
  }
  if (body.kind === 'lend') {
    const a = tok(body.activity_token);
    const hs = Array.isArray(body.holdings) ? body.holdings : null;
    if (!scoped || a === false || !hs || !hs.length || hs.length > 16) return null;
    const holdings = hs.map((h) => (h && SYMBOL.test(h.symbol ?? '') && num(h.amount, 0, 1e15) && typeof h.borrowed === 'boolean' && typeof h.stable === 'boolean' && num(h.weight, 0, 10)
      && (h.reserve === undefined || SOLANA.test(h.reserve))
      ? { symbol: h.symbol, amount: h.amount, borrowed: h.borrowed, stable: h.stable, weight: h.weight, ...(h.reserve ? { reserve: h.reserve } : {}) } : null));
    if (holdings.includes(null)) return null;
    return { kind: 'lend', ...base, network: body.network, address: body.address, holdings, net_apy: num(body.net_apy, -10, 10) ? body.net_apy : 0, activity_token: a };
  }
  if (body.kind === 'predict') {
    const hs = Array.isArray(body.held) ? body.held : null, s = tok(body.start_token);
    if (!scoped || !hs || !hs.length || hs.length > 24 || s === false) return null;
    const venue = (h) => (h.ticker === undefined ? SOLANA.test(h.market ?? '') : h.market === undefined && TICKER.test(h.ticker) && body.network === 'solana-mainnet');
    const held = hs.map((h) => (h && venue(h) && Number.isInteger(h.end_ts) && num(h.yes, 0, 1e12) && num(h.no, 0, 1e12) && text(h.name, 64) && (h.chance === undefined || num(h.chance, 0, 1))
      ? { ...(h.ticker ? { ticker: h.ticker } : { market: h.market }), name: text(h.name, 64), end_ts: h.end_ts, yes: h.yes, no: h.no, ...(h.chance !== undefined ? { chance: h.chance } : {}) } : null));
    if (held.includes(null)) return null;
    const ids = new Set(held.map((h) => h.market ?? h.ticker));
    const running = Array.isArray(body.running) ? body.running.filter((x) => ids.has(x)).slice(0, 24) : [];
    return { kind: 'predict', ...base, network: body.network, address: body.address, held, start_token: s, running };
  }
  if (body.kind === 'keeper') {
    const name = text(body.name, 40);
    if (!scoped || !SOLANA.test(body.request ?? '') || !SOLANA.test(body.position ?? '') || !num(body.size_before, 0, 1e12) || !SYMBOL.test(body.symbol ?? '') || !name) return null;
    if (body.change !== undefined && body.change !== 'increase' && body.change !== 'decrease') return null;
    return { kind: 'keeper', ...base, network: body.network, address: body.address, request: body.request, position: body.position, size_before: body.size_before, symbol: body.symbol, name,
      decrease: body.change === undefined ? null : body.change === 'decrease' ? 1 : 0 };
  }
  if (body.kind === 'trigger') {
    const name = text(body.name, 40);
    if (!scoped || !SOLANA.test(body.request ?? '') || !SOLANA.test(body.position ?? '') || !SYMBOL.test(body.symbol ?? '') || !name || !SIDES.includes(body.side)) return null;
    if ((body.order !== 'tp' && body.order !== 'sl') || !pos(body.price) || !pos(body.entry) || !num(body.size_before, 0.01, 1e12)) return null;
    return { kind: 'trigger', ...base, network: body.network, address: body.address, request: body.request, position: body.position, symbol: body.symbol, name, side: body.side,
      order: body.order, price: body.price, entry: body.entry, size_before: body.size_before };
  }
  if (body.kind === 'velocity') {
    const ms = Array.isArray(body.markets) ? body.markets : null;
    if (!scoped || !SOLANA.test(body.account ?? '') || !ms || ms.length > 16) return null;
    const markets = ms.map((m) => (m && Number.isInteger(m.index) && m.index >= 0 && m.index < 65536 && SYMBOL.test(m.symbol ?? '') && (m.name === undefined || text(m.name, 40))
      ? { index: m.index, symbol: m.symbol, ...(m.name ? { name: text(m.name, 40) } : {}) } : null));
    if (markets.includes(null)) return null;
    const cancelled = Array.isArray(body.cancelled) ? body.cancelled.filter((x) => Number.isInteger(x) && x >= 0 && x < 2 ** 32).slice(0, 32) : [];
    return { kind: 'velocity', ...base, network: body.network, address: body.address, account: body.account, markets, cancelled };
  }
  if (body.kind === 'market') {
    const s = tok(body.start_token);
    if (!s || !d.ASSETS.includes(body.asset) || !LEVERAGES.includes(body.leverage) || !SIDES.includes(body.side)) return null;
    return { kind: 'market', ...base, asset: body.asset, leverage: body.leverage, side: body.side, start_token: s };
  }
  return null;
}

async function readJson(request) {
  if (!(request.headers.get('content-type') || '').toLowerCase().startsWith('application/json')) return null;
  const raw = await request.text();
  if (raw.length > MAX_BODY) return null;
  try {
    const v = JSON.parse(raw);
    return v && typeof v === 'object' && !Array.isArray(v) ? v : null;
  } catch {
    return null;
  }
}

async function sameSecret(a, b) {
  const h = async (s) => new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
  const [x, y] = await Promise.all([h(a), h(b)]);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

async function pool(items, n, fn) {
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => {
    while (i < items.length) await fn(items[i++]);
  }));
}

export function createApp({ now = () => Math.floor(Date.now() / 1000), keysFor = jwksCache(), fetchImpl = (u, i) => fetch(u, i), apnsFor = (env) => makeApns({ env, fetchImpl, now }) } = {}) {
  const apnsCache = new WeakMap();
  const apnsOf = (env) => {
    let a = apnsCache.get(env);
    if (!a) apnsCache.set(env, (a = apnsFor(env)));
    return a;
  };
  const appIds = (env) => [env.PRIVY_APP_ID_PROD, env.PRIVY_APP_ID_DEV].filter((v) => typeof v === 'string' && v.length > 0);

  async function user(request, env) {
    const h = request.headers.get('authorization') ?? '';
    if (!h.startsWith('Bearer ')) return null;
    return verifyPrivyToken(h.slice(7), { appIds: appIds(env), keysFor, now: now() });
  }

  async function owned(db, table, sub, b) {
    const owner = await db.prepare(`SELECT user_id FROM ${table} WHERE network = ?1 AND address = ?2 AND device = ?3 LIMIT 1`).bind(b.network, b.address, b.device).first('user_id');
    return !owner || owner === sub;
  }

  async function registerLive(db, sub, b, t, country) {
    const table = b.kind === 'trigger' ? 'triggers' : b.kind;
    if (!(await owned(db, table, sub, b))) return { status: 'forbidden' };
    if (b.kind === 'alerts') {
      await db.prepare(
        'INSERT INTO alerts (network, address, device, user_id, bundle, env, alert_token, levels, amounts, quiet, tz, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12) ' +
          'ON CONFLICT (network, address, device) DO UPDATE SET bundle = ?5, env = ?6, alert_token = ?7, levels = ?8, amounts = ?9, quiet = ?10, tz = ?11, updated_at = ?12',
      ).bind(b.network, b.address, b.device, sub, b.bundle, b.env, b.alert_token, JSON.stringify(b.levels), b.amounts ? 1 : 0, b.quiet ? JSON.stringify(b.quiet) : null, b.tz, t).run();
    } else if (b.kind === 'lend') {
      await db.prepare(
        'INSERT INTO lend (network, address, device, user_id, bundle, env, holdings, net_apy, activity_token, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10) ' +
          'ON CONFLICT (network, address, device) DO UPDATE SET bundle = ?5, env = ?6, holdings = ?7, net_apy = ?8, activity_token = COALESCE(?9, activity_token), updated_at = ?10',
      ).bind(b.network, b.address, b.device, sub, b.bundle, b.env, JSON.stringify(b.holdings), b.net_apy, b.activity_token, t).run();
    } else if (b.kind === 'predict') {
      const was = await db.prepare('SELECT started FROM predict WHERE network = ?1 AND address = ?2 AND device = ?3').bind(b.network, b.address, b.device).first('started');
      const started = { ...(was ? JSON.parse(was) : {}), ...Object.fromEntries(b.running.map((id) => [id, t])) };
      await db.prepare(
        'INSERT INTO predict (network, address, device, user_id, bundle, env, held, start_token, started, country, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11) ' +
          'ON CONFLICT (network, address, device) DO UPDATE SET bundle = ?5, env = ?6, held = ?7, start_token = COALESCE(?8, start_token), started = ?9, country = ?10, updated_at = ?11',
      ).bind(b.network, b.address, b.device, sub, b.bundle, b.env, JSON.stringify(b.held), b.start_token, JSON.stringify(started), COUNTRY.test(country ?? '') ? country : null, t).run();
    } else if (b.kind === 'trigger') {
      const have = await db.prepare('SELECT COUNT(*) AS n FROM triggers WHERE user_id = ?1 AND NOT (network = ?2 AND address = ?3 AND device = ?4 AND request = ?5)').bind(sub, b.network, b.address, b.device, b.request).first('n');
      if (have >= MAX_TRIGGERS_PER_USER) return { status: 'limit' };
      await db.prepare(
        'INSERT INTO triggers (network, address, device, request, user_id, bundle, env, position, symbol, name, side, kind, price, entry, size_before, updated_at) ' +
          'VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16) ' +
          'ON CONFLICT (network, address, device, request) DO UPDATE SET bundle = ?6, env = ?7, position = ?8, symbol = ?9, name = ?10, side = ?11, kind = ?12, price = ?13, entry = ?14, size_before = ?15, updated_at = ?16',
      ).bind(b.network, b.address, b.device, b.request, sub, b.bundle, b.env, b.position, b.symbol, b.name, b.side, b.order, b.price, b.entry, b.size_before, t).run();
    } else if (b.kind === 'velocity') {
      const was = await db.prepare('SELECT account, watch FROM velocity WHERE network = ?1 AND address = ?2 AND device = ?3').bind(b.network, b.address, b.device).first();
      const w = was && was.account === b.account && was.watch ? JSON.parse(was.watch) : {};
      for (const id of b.cancelled) (w.ign ??= {})[id] = t;
      await db.prepare(
        'INSERT INTO velocity (network, address, device, user_id, bundle, env, account, markets, watch, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10) ' +
          'ON CONFLICT (network, address, device) DO UPDATE SET bundle = ?5, env = ?6, account = ?7, markets = ?8, watch = ?9, updated_at = ?10',
      ).bind(b.network, b.address, b.device, sub, b.bundle, b.env, b.account, JSON.stringify(Object.fromEntries(b.markets.map((m) => [m.index, m]))), JSON.stringify(w), t).run();
    } else {
      const n = await db.prepare('SELECT COUNT(*) AS n FROM keeper WHERE user_id = ?1').bind(sub).first('n');
      if (n >= MAX_KEEPER_PER_USER) return { status: 'limit' };
      await db.prepare(
        'INSERT INTO keeper (network, address, device, request, user_id, bundle, env, position, size_before, symbol, name, created_at, decrease) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13) ' +
          'ON CONFLICT (network, address, device, request) DO NOTHING',
      ).bind(b.network, b.address, b.device, b.request, sub, b.bundle, b.env, b.position, b.size_before, b.symbol, b.name, t, b.decrease).run();
    }
    return { status: 'ok' };
  }

  const LIVE = ['alerts', 'lend', 'predict', 'keeper', 'trigger', 'velocity'];

  async function register(db, sub, b, t, country) {
    if (LIVE.includes(b.kind)) return registerLive(db, sub, b, t, country);
    if (b.kind === 'market') {
      await db.prepare(
        'INSERT INTO markets (device, user_id, bundle, env, asset, leverage, side, start_token, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9) ' +
          'ON CONFLICT (device, asset, leverage, side) DO UPDATE SET user_id = ?2, bundle = ?3, env = ?4, start_token = ?8, updated_at = ?9',
      ).bind(b.device, sub, b.bundle, b.env, b.asset, b.leverage, b.side, b.start_token, t).run();
      return { status: 'ok' };
    }
    const owner = await db.prepare('SELECT user_id FROM positions WHERE network = ?1 AND address = ?2 AND position = ?3 AND device = ?4').bind(b.network, b.address, b.position, b.device).first('user_id');
    if (owner && owner !== sub) return { status: 'forbidden' };
    if (!owner) {
      const n = await db.prepare('SELECT COUNT(*) AS n FROM positions WHERE user_id = ?1').bind(sub).first('n');
      if (n >= MAX_POSITIONS_PER_USER) return { status: 'limit' };
    }
    await db.prepare(
      'INSERT INTO positions (network, address, position, device, user_id, bundle, env, asset, side, leverage, entry, liq, notional, title, activity_token, start_token, updated_at) ' +
        'VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17) ' +
        'ON CONFLICT (network, address, position, device) DO UPDATE SET bundle = ?6, env = ?7, asset = ?8, side = ?9, leverage = ?10, entry = ?11, liq = ?12, notional = ?13, title = ?14, ' +
        'activity_token = COALESCE(?15, activity_token), start_token = COALESCE(?16, start_token), updated_at = ?17',
    ).bind(b.network, b.address, b.position, b.device, sub, b.bundle, b.env, b.asset, b.side, b.leverage, b.entry, b.liq, b.notional, b.title, b.activity_token, b.start_token, t).run();
    return { status: 'ok' };
  }

  async function unregister(db, sub, b) {
    if (!b || !DEVICE.test(b.device ?? '')) return null;
    if (b.kind === 'position') {
      if (!SOLANA.test(b.address ?? '') || typeof b.network !== 'string') return null;
      if (b.position !== undefined && !POSITION.test(b.position)) return null;
      const r = b.position === undefined
        ? await db.prepare('DELETE FROM positions WHERE user_id = ?1 AND device = ?2 AND network = ?3 AND address = ?4').bind(sub, b.device, b.network, b.address).run()
        : await db.prepare('DELETE FROM positions WHERE user_id = ?1 AND device = ?2 AND network = ?3 AND address = ?4 AND position = ?5').bind(sub, b.device, b.network, b.address, b.position).run();
      return { status: 'ok', removed: r.meta.changes };
    }
    if (b.kind === 'market') {
      if (!d.ASSETS.includes(b.asset) || !LEVERAGES.includes(b.leverage) || !SIDES.includes(b.side)) return null;
      const r = await db.prepare('DELETE FROM markets WHERE user_id = ?1 AND device = ?2 AND asset = ?3 AND leverage = ?4 AND side = ?5').bind(sub, b.device, b.asset, b.leverage, b.side).run();
      return { status: 'ok', removed: r.meta.changes };
    }
    if (LIVE.includes(b.kind)) {
      if (!SOLANA.test(b.address ?? '') || typeof b.network !== 'string') return null;
      const table = b.kind === 'trigger' ? 'triggers' : b.kind, byRequest = b.kind === 'keeper' || b.kind === 'trigger';
      if (byRequest && b.request !== undefined && !SOLANA.test(b.request)) return null;
      const r = byRequest && b.request
        ? await db.prepare(`DELETE FROM ${table} WHERE user_id = ?1 AND device = ?2 AND network = ?3 AND address = ?4 AND request = ?5`).bind(sub, b.device, b.network, b.address, b.request).run()
        : await db.prepare(`DELETE FROM ${table} WHERE user_id = ?1 AND device = ?2 AND network = ?3 AND address = ?4`).bind(sub, b.device, b.network, b.address).run();
      return { status: 'ok', removed: r.meta.changes };
    }
    if (b.kind === 'all') {
      const r = await db.batch(['positions', 'markets', 'alerts', 'lend', 'predict', 'keeper', 'triggers', 'velocity'].map((x) => db.prepare(`DELETE FROM ${x} WHERE user_id = ?1 AND device = ?2`).bind(sub, b.device)));
      return { status: 'ok', removed: r.reduce((n, x) => n + x.meta.changes, 0) };
    }
    return null;
  }

  async function channels(db, bundle, e) {
    const { results } = await db.prepare('SELECT name, channel_id FROM channels WHERE bundle = ?1 AND env = ?2').bind(bundle, e).all();
    return Object.fromEntries(results.map((r) => [r.name, r.channel_id]));
  }

  async function ensureChannels(env, bundle, e, t) {
    const have = await channels(env.DB, bundle, e);
    const created = [], failed = [];
    for (const name of d.CHANNELS.filter((n) => !have[n])) {
      try {
        const r = await apnsOf(env).createChannel({ env: e, bundle });
        if (!r.channel) {
          failed.push({ name, status: r.status, reason: r.reason });
          continue;
        }
        await env.DB.prepare('INSERT INTO channels (name, bundle, env, channel_id, created_at) VALUES (?1, ?2, ?3, ?4, ?5)').bind(name, bundle, e, r.channel, t).run();
        created.push(name);
      } catch (err) {
        failed.push({ name, status: 0, reason: err?.message ?? 'error' });
      }
    }
    return { created, failed, channels: await channels(env.DB, bundle, e) };
  }

  async function admin(request, env, url, t) {
    const h = request.headers.get('authorization') ?? '';
    if (!env.ADMIN_TOKEN || !h.startsWith('Bearer ') || !(await sameSecret(h.slice(7), env.ADMIN_TOKEN))) return reply({ status: 'unauthorized' }, 401);
    const b = await readJson(request);
    if (!b || !list(env.BUNDLES).includes(b.bundle) || !ENVS.includes(b.env)) return reply({ status: 'invalid' }, 400);
    if (url.pathname === '/admin/channels') return reply({ status: 'ok', ...(await ensureChannels(env, b.bundle, b.env, t)) });
    if (url.pathname === '/admin/channels/import') {
      const c = b.channels && typeof b.channels === 'object' ? b.channels : {};
      const rows = Object.entries(c).filter(([n, id]) => d.CHANNELS.includes(n) && typeof id === 'string' && /^[A-Za-z0-9+/=]{4,200}$/.test(id));
      if (!rows.length) return reply({ status: 'invalid' }, 400);
      await env.DB.batch(rows.map(([n, id]) => env.DB.prepare('INSERT INTO channels (name, bundle, env, channel_id, created_at) VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT (name, bundle, env) DO UPDATE SET channel_id = ?4, created_at = ?5').bind(n, b.bundle, b.env, id, t)));
      return reply({ status: 'ok', imported: rows.length });
    }
    return reply({ status: 'not_found' }, 404);
  }

  async function handle(request, env) {
    const url = new URL(request.url);
    const t = now();
    if (url.pathname === '/health') return reply({ status: 'ok', version: pkg.version, apns: /^[A-Z0-9]{10}$/.test(env.APNS_KEY_ID ?? '') && !!env.APNS_KEY_P8, time: t });
    const ip = request.headers.get('cf-connecting-ip') ?? 'unknown';
    if (env.IP_LIMIT) {
      try {
        if (!(await env.IP_LIMIT.limit({ key: ip })).success) return reply({ status: 'limited' }, 429, { 'retry-after': '60' });
      } catch {}
    }
    if (url.pathname.startsWith('/admin/') && request.method === 'POST') return admin(request, env, url, t);
    if (url.pathname === '/v1/channels' && request.method === 'GET') {
      const bundle = url.searchParams.get('bundle'), e = url.searchParams.get('env');
      if (!list(env.BUNDLES).includes(bundle) || !ENVS.includes(e)) return reply({ status: 'invalid' }, 400);
      return reply({ status: 'ok', channels: await channels(env.DB, bundle, e) }, 200, { 'cache-control': 'public, max-age=300' });
    }
    if ((url.pathname === '/v1/register' || url.pathname === '/v1/unregister') && request.method === 'POST') {
      const u = await user(request, env);
      if (!u) return reply({ status: 'unauthorized' }, 401);
      const body = await readJson(request);
      if (url.pathname === '/v1/register') {
        const b = clean(body, env);
        if (!b) return reply({ status: 'invalid' }, 400);
        const r = await register(env.DB, u.sub, b, t, request.cf?.country);
        return reply(r, r.status === 'ok' ? 200 : r.status === 'forbidden' ? 403 : 409);
      }
      const r = await unregister(env.DB, u.sub, body);
      return r ? reply(r) : reply({ status: 'invalid' }, 400);
    }
    return reply({ status: 'not_found' }, 404);
  }

  async function feed(env, path, used) {
    const tries = [env.PRICES && (() => env.PRICES.fetch('https://0xio-x-prices' + path)), env.PRICES_URL && (() => fetchImpl(env.PRICES_URL + path, { signal: AbortSignal.timeout(10_000) }))].filter(Boolean);
    for (const go of tries) {
      used.n++;
      try {
        const res = await go();
        if (res.ok) return await res.json();
      } catch {}
    }
    return null;
  }

  async function rpc(env, network, keys, used) {
    const path = network === 'solana-mainnet' ? '/mainnet' : network === 'solana-devnet' ? '/devnet' : null;
    if (!path || !keys.length) return null;
    const init = { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'getMultipleAccounts', params: [keys, { encoding: 'base64', commitment: 'confirmed' }] }) };
    const tries = [env.RPC && (() => env.RPC.fetch('https://0xio-x-rpc' + path, init)), env.RPC_URL && (() => fetchImpl(env.RPC_URL + path, { ...init, signal: AbortSignal.timeout(10_000) }))].filter(Boolean);
    for (const go of tries) {
      used.n++;
      try {
        const res = await go();
        const v = res.ok ? (await res.json())?.result?.value : null;
        if (Array.isArray(v) && v.length === keys.length) return v.map((a) => (a?.data?.[0] ? Uint8Array.from(atob(a.data[0]), (c) => c.charCodeAt(0)) : null));
      } catch {}
    }
    return null;
  }

  async function rpcGet(env, path, used, headers = {}) {
    const tries = [env.RPC && (() => env.RPC.fetch('https://0xio-x-rpc' + path, { headers })), env.RPC_URL && (() => fetchImpl(env.RPC_URL + path, { headers, signal: AbortSignal.timeout(10_000) }))].filter(Boolean);
    for (const go of tries) {
      used.n++;
      try {
        const res = await go();
        if (res.ok) return await res.json();
        if (res.status < 500 && res.status !== 429) return null;
      } catch {}
    }
    return null;
  }

  // Earn and Borrow APY of every reserve the rpc Worker lists for the network, read from the reserve accounts.
  async function reserveRates(env, network, used) {
    const net = SOLANA_NET[network];
    const lend = net ? await rpcGet(env, '/v1/lend?network=' + net, used) : null;
    const keys = [...new Set((Array.isArray(lend?.markets) ? lend.markets : []).flatMap((m) => (Array.isArray(m?.reserves) ? m.reserves : [])).filter((k) => SOLANA.test(k ?? '')))].slice(0, RPC_KEYS);
    const data = keys.length ? await rpc(env, network, keys, used) : null;
    if (!data) return null;
    return keys.map((k, i) => ({ reserve: k, ...chain.reserve(data[i]) })).filter((r) => r.name && Number.isFinite(r.supply) && Number.isFinite(r.borrow) && SYMBOL.test(r.name));
  }

  // Free plan: 50 subrequests per invocation, D1 calls included (a batch is one). Feeds, D1 and pushes share them, with a margin for an APNs token retry.
  async function tick(env) {
    const t = now();
    const db = env.DB, apns = apnsOf(env);
    const stats = { broadcast: 0, device: 0, start: 0, alert: 0, dead: 0, failed: 0, skipped: 0, fetches: 0 };
    const used = { n: 0 }, d1 = { n: 3 };
    const even = Math.floor(t / 60) % 2 === 0;
    const [odds, crowding, flow] = await Promise.all([feed(env, '/v1/odds', used), even ? feed(env, '/v1/crowding', used) : null, even ? null : feed(env, '/v1/flow', used)]);
    const { results: chRows } = await db.prepare('SELECT name, bundle, env, channel_id FROM channels').all();
    const { results: stRows } = await db.prepare('SELECT name, body, sent_at, alert_at FROM state').all();
    const states = new Map(stRows.map((r) => [r.name, { body: JSON.parse(r.body), sent_at: r.sent_at, alert_at: r.alert_at }]));
    const writes = [];
    const cands = [];
    const saveState = (name, next, alert) =>
      writes.push(db.prepare('INSERT INTO state (name, body, sent_at, alert_at) VALUES (?1, ?2, ?3, ?4) ON CONFLICT (name) DO UPDATE SET body = ?2, sent_at = ?3, alert_at = ?4')
        .bind(name, JSON.stringify(next), t, alert ? t : states.get(name)?.alert_at ?? 0));

    function channel(name, next, decision, alert) {
      if (!next || !decision) return;
      const rows = chRows.filter((r) => r.name === name);
      if (!rows.length) return void saveState(name, next, alert);
      let saved = false;
      for (const c of rows) {
        cands.push({ rank: 0, at: 0, run: async () => {
          const r = await apns.broadcast({ env: c.env, bundle: c.bundle, channel: c.channel_id, payload: d.update(next, t, alert), priority: decision.priority });
          if (r.status !== 200) return void stats.failed++;
          stats.broadcast++;
          if (!saved) (saved = true), saveState(name, next, alert);
        } });
      }
    }

    const ups = [];
    if (odds?.assets) {
      for (const asset of d.ASSETS) {
        const a = odds.assets[asset];
        if (!a) continue;
        for (const lev of LEVERAGES) {
          const name = d.oddsChannel(asset, lev), prev = states.get(name);
          const next = d.marketState(a, lev, prev?.body, t);
          if (!next) continue;
          const dec = d.decideOdds(prev?.body, next, prev?.sent_at ?? 0, t);
          channel(name, next, dec, dec?.alert ? d.oddsAlert(asset, lev, dec.alert, next[dec.alert].odds) : null);
          for (const side of SIDES) if (prev && d.shouldStart(prev.body[side]?.level, next[side].level, 0, t)) ups.push({ asset, lev, side, next });
        }
      }
    }
    if (crowding?.assets) {
      for (const asset of d.ASSETS) {
        const c = crowding.assets[asset];
        if (!c) continue;
        const name = d.crowdingChannel(asset), prev = states.get(name), next = d.crowdingState(c, t);
        const dec = d.decideCrowding(prev?.body, next, prev?.sent_at ?? 0, prev?.alert_at ?? 0, t);
        channel(name, next, dec, dec?.alert ? d.crowdingAlert(asset, next) : null);
      }
    }
    if (flow) {
      const prev = states.get(d.FLOW_CHANNEL), next = d.flowState(flow, t);
      if (next) {
        const dec = d.decideFlow(prev?.body, next, prev?.sent_at ?? 0, prev?.alert_at ?? 0, t);
        channel(d.FLOW_CHANNEL, next, dec, dec?.alert ? d.flowAlert(next) : null);
      }
    }

    const subs = ups.length ? (d1.n++, (await db.prepare('SELECT device, bundle, env, asset, leverage, side, start_token, last_start_at FROM markets').all()).results) : [];
    for (const u of ups) {
      for (const m of subs.filter((x) => x.asset === u.asset && x.leverage === u.lev && x.side === u.side)) {
        const ch = chRows.find((r) => r.name === d.oddsChannel(u.asset, u.lev) && r.bundle === m.bundle && r.env === m.env);
        if (!ch || t - m.last_start_at < d.START_COOLDOWN_S) continue;
        cands.push({ rank: 1, at: m.last_start_at, run: async () => {
          const payload = d.start(u.next, t, 'OddsActivity', { asset: u.asset, leverage: u.lev, side: u.side }, { 'input-push-channel': ch.channel_id }, d.oddsAlert(u.asset, u.lev, u.side, u.next[u.side].odds));
          const r = await apns.device({ env: m.env, bundle: m.bundle, token: m.start_token, payload, priority: 10 });
          if (r.status === 200) {
            stats.start++;
            writes.push(db.prepare('UPDATE markets SET last_start_at = ?1 WHERE device = ?2 AND asset = ?3 AND leverage = ?4 AND side = ?5').bind(t, m.device, u.asset, u.lev, u.side));
          } else if (deadToken(r)) {
            stats.dead++;
            writes.push(db.prepare('DELETE FROM markets WHERE device = ?1 AND asset = ?2 AND leverage = ?3 AND side = ?4').bind(m.device, u.asset, u.lev, u.side));
          } else stats.failed++;
        } });
      }
    }

    const [aR, lR, pR, kR, posR, rR, tR, vR] = await db.batch([...['alerts', 'lend', 'predict', 'keeper'].map((x) => db.prepare(`SELECT * FROM ${x}`)),
      db.prepare('SELECT * FROM positions WHERE activity_token IS NOT NULL OR start_token IS NOT NULL'), ...['rates', 'triggers', 'velocity'].map((x) => db.prepare(`SELECT * FROM ${x}`))]);
    const keyOf = (r) => r.network + '|' + r.address + '|' + r.device;
    const alertBy = new Map(aR.results.map((r) => [keyOf(r), { ...r, lv: live.levels(JSON.parse(r.levels)) }]));
    const sendAlert = (to, a) => cands.push({ rank: 2, at: 0, run: async () => {
      const r = await apns.alert({ env: to.env, bundle: to.bundle, token: to.alert_token, payload: live.alertPayload(a, t, live.quiet(to, t)), collapse: a.key });
      if (r.status === 200) stats.alert++;
      else if (deadToken(r)) {
        stats.dead++;
        writes.push(db.prepare('DELETE FROM alerts WHERE network = ?1 AND address = ?2 AND device = ?3').bind(to.network, to.address, to.device));
      } else stats.failed++;
    } });

    const rates = new Map();
    for (const r of rR.results) rates.set(r.network + '|' + r.reserve, { reserve: r.reserve, name: r.symbol, supply: r.supply_apy, borrow: r.borrow_apy, active: !!r.active, network: r.network, at: r.updated_at });
    for (const net of new Set(lR.results.map((r) => r.network))) {
      const have = [...rates.values()].filter((r) => r.network === net);
      if (have.length && Math.min(...have.map((r) => r.at)) > t - RATE_TTL_S) continue;
      const fresh = await reserveRates(env, net, used);
      for (const r of fresh ?? []) {
        rates.set(net + '|' + r.reserve, { ...r, network: net, at: t });
        writes.push(db.prepare('INSERT INTO rates (network, reserve, symbol, supply_apy, borrow_apy, active, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7) ' +
          'ON CONFLICT (network, reserve) DO UPDATE SET symbol = ?3, supply_apy = ?4, borrow_apy = ?5, active = ?6, updated_at = ?7').bind(net, r.reserve, r.name, r.supply, r.borrow, r.active ? 1 : 0, t));
      }
    }
    const rateOf = (net) => (h) => rates.get(net + '|' + h.reserve) ?? (h.reserve ? null : [...rates.values()].find((r) => r.network === net && r.name === h.symbol && r.active) ?? null);

    const prices = lR.results.length || tR.results.length ? (await feed(env, '/v1/prices', used))?.prices : null;
    for (const row of prices ? lR.results : []) {
      const al = alertBy.get(keyOf(row)), l = al?.lv ?? live.levels(null), amounts = true;
      const hs = JSON.parse(row.holdings), h = live.health(hs, prices), w = row.watch ? JSON.parse(row.watch) : {};
      const { state, alert } = live.checkHealth(w.health, h?.health, l, t);
      const liq = h ? live.liquidationPrice(hs, prices, h.unhealthy, h.debt) : null;
      const copy = alert === 'critical' ? { key: 'lend-critical', ...live.lendCriticalCopy(h.health, liq) }
        : alert ? { key: 'lend-warn', ...live.lendWarnCopy(h.health, l, liq?.symbol, liq ? prices[liq.symbol]?.change_24h_pct : null) } : null;
      if (copy && al) sendAlert(al, copy);
      const where = 'WHERE network = ?2 AND address = ?3 AND device = ?4', key = [row.network, row.address, row.device];
      const rate = rateOf(row.network), lr = live.lendRates(hs, prices, rate);
      const supplied = hs.filter((x) => !x.borrowed).map((x) => [x, rate(x)]).filter(([, r]) => r).map(([x, r]) => ({ key: r.reserve, symbol: x.symbol, apy: r.supply }));
      const rw = row.rate_watch ?? '{}', rc = live.checkRate(JSON.parse(rw), supplied, al ? l : { ...l, rate: false }, t);
      if (rc.hit) {
        const best = [...rates.values()].filter((r) => r.network === row.network && r.active && r.name !== rc.hit.symbol).sort((a, b) => b.supply - a.supply)[0];
        sendAlert(al, live.rateCopy(rc.hit, best && { symbol: best.name, apy: best.supply }));
      }
      if (JSON.stringify(rc.state) !== rw) writes.push(db.prepare(`UPDATE lend SET rate_watch = ?1 ${where}`).bind(JSON.stringify(rc.state), ...key));
      const netAPY = lr ? Math.round(lr.net * 1e6) / 1e6 : row.net_apy;
      writes.push(db.prepare(`UPDATE lend SET watch = ?1 ${where}`).bind(JSON.stringify({ health: state, sent: w.sent ?? null, apy: w.apy ?? null }), ...key));
      const moved = h && (w.sent == null || Math.abs(h.health - w.sent) >= 0.01 || (w.apy != null && Math.abs(netAPY - w.apy) >= 0.0005) || t - row.last_sent_at >= d.HEARTBEAT_S);
      if (row.activity_token && moved && (copy || t - row.last_sent_at >= d.ROUTINE_GAP_S)) {
        const st = { job: false, verb: '', amount: 0, symbol: liq?.symbol ?? '', step: 0, rateLabel: lr ? 'Earn APY' : '', rate: lr ? Math.round(lr.earn * 1e6) / 1e6 : 0, health: Math.round(h.health * 1e4) / 1e4, netAPY,
          ...(liq ? { liq: { symbol: liq.symbol, price: liq.price, now: prices[liq.symbol]?.price ?? 0 } } : {}), low: l.health_critical + 0.05, amounts, asOf: t };
        cands.push({ rank: copy ? 2 : 3, at: row.last_sent_at, run: async () => {
          const r = await apns.device({ env: row.env, bundle: row.bundle, token: row.activity_token, payload: d.update(st, t, copy ? { title: copy.title, body: copy.body } : null), priority: copy ? 10 : 5 });
          if (r.status === 200) {
            stats.device++;
            writes.push(db.prepare(`UPDATE lend SET watch = ?1, last_sent_at = ?5 ${where}`).bind(JSON.stringify({ health: state, sent: st.health, apy: netAPY }), ...key, t));
          } else if (deadToken(r)) {
            stats.dead++;
            writes.push(db.prepare('UPDATE lend SET activity_token = NULL WHERE network = ?1 AND address = ?2 AND device = ?3').bind(...key));
          } else stats.failed++;
        } });
      }
    }

    const pending = kR.results.filter((k) => t - k.created_at <= live.KEEPER_MAX_AGE_S);
    for (const k of kR.results.filter((k) => t - k.created_at > live.KEEPER_MAX_AGE_S)) {
      writes.push(db.prepare('DELETE FROM keeper WHERE network = ?1 AND address = ?2 AND device = ?3 AND request = ?4').bind(k.network, k.address, k.device, k.request));
    }
    for (const r of tR.results.filter((r) => t - r.updated_at > TRIGGER_TTL_S)) {
      writes.push(db.prepare('DELETE FROM triggers WHERE network = ?1 AND address = ?2 AND device = ?3 AND request = ?4').bind(r.network, r.address, r.device, r.request));
    }
    const trig = tR.results.filter((r) => t - r.updated_at <= TRIGGER_TTL_S);
    const held = pR.results.map((r) => ({ row: r, held: JSON.parse(r.held) }));
    const accounts = new Map();
    const want = (net) => [...new Set([
      ...pending.filter((k) => k.network === net).flatMap((k) => [k.request, k.position]),
      ...trig.filter((r) => r.network === net).flatMap((r) => [r.request, r.position]),
      ...vR.results.filter((v) => v.network === net).map((v) => v.account),
      ...held.filter((x) => x.row.network === net).flatMap((x) => x.held.filter((h) => h.market).map((h) => h.market)),
    ])];
    let calls = 0;
    for (const net of new Set([...pending, ...trig, ...vR.results, ...held.map((x) => x.row)].map((r) => r.network))) {
      const keys = want(net);
      for (let i = 0; i < keys.length && calls < RPC_CALLS; i += RPC_KEYS, calls++) {
        const chunk = keys.slice(i, i + RPC_KEYS), data = await rpc(env, net, chunk, used);
        if (data) chunk.forEach((k, j) => accounts.set(net + '|' + k, data[j]));
      }
    }
    const acct = (net, k) => accounts.get(net + '|' + k);
    const read = (net, k) => accounts.has(net + '|' + k);

    const ended = new Set();
    const posKey = (r) => [r.network, r.address, r.position, r.device].join('|');
    const posRow = (net, address, device, position) => posR.results.find((p) => p.network === net && p.address === address && p.device === device && p.position === position && p.activity_token);
    function settle(p, closed, cleared) {
      if (!p || ended.has(posKey(p))) return;
      const where = 'WHERE network = ?1 AND address = ?2 AND position = ?3 AND device = ?4', key = [p.network, p.address, p.position, p.device];
      const last = p.last_body ? JSON.parse(p.last_body) : null;
      if (closed) {
        ended.add(posKey(p));
        writes.push(db.prepare(`DELETE FROM positions ${where}`).bind(...key));
        if (!last) return;
        cands.push({ rank: 2, at: 0, run: async () => {
          const r = await apns.device({ env: p.env, bundle: p.bundle, token: p.activity_token, payload: live.end({ ...last, asOf: t }, t), priority: 10 });
          if (r.status === 200) stats.device++;
          else if (deadToken(r)) stats.dead++;
          else stats.failed++;
        } });
        return;
      }
      if (!last || !cleared) return;
      ended.add(posKey(p));
      const next = { ...last, [cleared]: null, asOf: t };
      cands.push({ rank: 2, at: 0, run: async () => {
        const r = await apns.device({ env: p.env, bundle: p.bundle, token: p.activity_token, payload: d.update(next, t), priority: 10 });
        if (r.status === 200) {
          stats.device++;
          writes.push(db.prepare(`UPDATE positions SET last_body = ?5, last_sent_at = ?6 ${where}`).bind(...key, JSON.stringify(next), t));
        } else if (deadToken(r)) {
          stats.dead++;
          writes.push(db.prepare(`UPDATE positions SET activity_token = NULL ${where}`).bind(...key));
        } else stats.failed++;
      } });
    }
    const jupiterId = (r, position) => 'jupiter:' + r.network + ':' + r.address + ':' + position;

    for (const k of pending) {
      if (!read(k.network, k.request)) continue;
      const reqData = acct(k.network, k.request), req = chain.jupiterRequest(reqData);
      if (req && k.decrease == null) writes.push(db.prepare('UPDATE keeper SET decrease = ?5 WHERE network = ?1 AND address = ?2 AND device = ?3 AND request = ?4').bind(k.network, k.address, k.device, k.request, req.decrease ? 1 : 0));
      if (t - k.created_at < live.KEEPER_MIN_AGE_S) continue;
      const decrease = k.decrease ?? (req ? (req.decrease ? 1 : 0) : null);
      const res = decrease ? live.closeResult(k, reqData, chain.jupiterPosition(acct(k.network, k.position))) : live.keeperResult(k, reqData, acct(k.network, k.position));
      if (!res) continue;
      const al = alertBy.get(keyOf(k));
      if (al?.lv.perp) sendAlert(al, { key: (res.filled ? 'keeper-' : 'keeper-fail-') + k.symbol, title: res.title, body: res.body });
      if (res.closed) settle(posRow(k.network, k.address, k.device, jupiterId(k, k.position)), true);
      writes.push(db.prepare('DELETE FROM keeper WHERE network = ?1 AND address = ?2 AND device = ?3 AND request = ?4').bind(k.network, k.address, k.device, k.request));
    }

    for (const r of trig) {
      if (!read(r.network, r.request)) continue;
      const res = live.triggerResult({ ...r }, acct(r.network, r.request), chain.jupiterPosition(acct(r.network, r.position)), prices?.[r.symbol]?.price);
      if (!res || res.wait) continue;
      writes.push(db.prepare('DELETE FROM triggers WHERE network = ?1 AND address = ?2 AND device = ?3 AND request = ?4').bind(r.network, r.address, r.device, r.request));
      if (res.silent) continue;
      const al = alertBy.get(keyOf(r));
      if (al?.lv.perp) sendAlert(al, { key: res.key, title: res.title, body: res.body });
      if (res.filled) settle(posRow(r.network, r.address, r.device, jupiterId(r, r.position)), res.closed, r.kind);
    }

    for (const v of vR.results) {
      if (!read(v.network, v.account)) continue;
      const where = 'WHERE network = ?1 AND address = ?2 AND device = ?3', key = [v.network, v.address, v.device];
      const user = chain.velocityUser(acct(v.network, v.account));
      if (!user || user.authority !== v.address) {
        writes.push(db.prepare(`DELETE FROM velocity ${where}`).bind(...key));
        continue;
      }
      const before = v.watch ?? '{}', r = live.velocityEvents(JSON.parse(before), user, JSON.parse(v.markets), t);
      const al = alertBy.get(keyOf(v));
      for (const e of r.events) {
        if (al?.lv.perp) sendAlert(al, { key: e.key, title: e.title, body: e.body });
        if (e.closed || e.trigger) settle(posRow(v.network, v.address, v.device, 'velocity:' + v.network + ':' + v.address + ':' + e.market), e.closed, e.trigger);
      }
      const next = JSON.stringify(r.watch);
      if (next !== before) writes.push(db.prepare(`UPDATE velocity SET watch = ?4 ${where}`).bind(...key, next));
    }

    let worldReads = 0;
    for (const { row, held: hs } of held) {
      const chainOf = {};
      for (const h of hs) {
        const m = h.market && read(row.network, h.market) ? live.market(acct(row.network, h.market)) : null;
        if (m) chainOf[h.market] = m;
      }
      const al = alertBy.get(keyOf(row));
      if (Object.keys(chainOf).length) {
        const before = row.watch ?? '{}';
        const r = live.predictAlerts(hs.filter((h) => h.market), chainOf, JSON.parse(before), al?.lv ?? live.levels(null), t, true);
        if (al) for (const a of r.alerts) sendAlert(al, a);
        const next = JSON.stringify(r.watch);
        if (next !== before) writes.push(db.prepare('UPDATE predict SET watch = ?1 WHERE network = ?2 AND address = ?3 AND device = ?4').bind(next, row.network, row.address, row.device));
      }
      if (!row.start_token) continue;
      const startedWas = row.started ?? '{}', started = JSON.parse(startedWas);
      const ids = new Set(hs.map((h) => h.market ?? h.ticker));
      for (const id of Object.keys(started)) if (!ids.has(id)) delete started[id];
      const open = hs.map((h) => {
        const c = h.market ? chainOf[h.market] : null;
        return { ...h, id: h.market ?? h.ticker, end_ts: c?.endTS > 0 ? c.endTS : h.end_ts, done: !!c?.resolved };
      }).filter((h) => !h.done);
      const lv = al?.lv ?? live.levels(null), skip = new Set(Object.keys(started));
      let pick = null, chance = null;
      for (let c = live.countdownPick(open, lv, t, skip); c && !pick; c = live.countdownPick(open, lv, t, skip)) {
        skip.add(c.id);
        if (!c.ticker) {
          if (c.chance != null) (pick = c), (chance = c.chance);
          continue;
        }
        if (worldReads >= WORLD_READS) break;
        worldReads++;
        const w = live.worldMarket(await rpcGet(env, '/v1/world/market/' + c.ticker, used, row.country ? { 'cf-ipcountry': row.country } : {}));
        if (!w?.live || w.yes == null || (w.closeTS && (t >= w.closeTS || t < w.closeTS - lv.lead_hours * 3600))) continue;
        pick = { ...c, end_ts: w.closeTS ?? c.end_ts };
        chance = w.yes;
      }
      if (pick) {
        const st = live.countdownState(pick, chance, t), copy = live.countdownCopy(pick, t), id = pick.id;
        const where = 'WHERE network = ?1 AND address = ?2 AND device = ?3', key = [row.network, row.address, row.device];
        cands.push({ rank: 2, at: 0, run: async () => {
          const r = await apns.device({ env: row.env, bundle: row.bundle, token: row.start_token, payload: live.predictStart(st, t, { scope: row.network + ':' + row.address, market: id }, copy, al ? live.quiet(al, t) : false), priority: 10 });
          if (r.status === 200) {
            stats.start++;
            writes.push(db.prepare(`UPDATE predict SET started = ?4 ${where}`).bind(...key, JSON.stringify({ ...started, [id]: t })));
          } else if (deadToken(r)) {
            stats.dead++;
            writes.push(db.prepare(`UPDATE predict SET start_token = NULL ${where}`).bind(...key));
          } else stats.failed++;
        } });
      }
      if (JSON.stringify(started) !== startedWas) writes.push(db.prepare('UPDATE predict SET started = ?4 WHERE network = ?1 AND address = ?2 AND device = ?3').bind(row.network, row.address, row.device, JSON.stringify(started)));
    }

    if (odds?.assets) {
      const rows = posR.results;
      for (const row of rows) {
        const a = odds.assets[row.asset];
        if (!a || ended.has(posKey(row))) continue;
        const prev = row.last_body ? JSON.parse(row.last_body) : null;
        const next = d.positionState(row, a, prev, t);
        if (!next) continue;
        const key = [row.network, row.address, row.position, row.device];
        const where = 'WHERE network = ?2 AND address = ?3 AND position = ?4 AND device = ?5';
        const al = alertBy.get(keyOf(row)), l = al?.lv ?? live.levels(null);
        Object.assign(next, live.positionExtras(row, a.price, l, true));
        if (al) {
          const lw = row.live_watch ?? '{}', r = live.checkDistance(JSON.parse(lw), next.distance, l, t);
          if (r.alert) sendAlert(al, { key: 'liq-' + row.position, ...live.distanceCopy(row.title, next.distance, row.liq) });
          if (JSON.stringify(r.state) !== lw) writes.push(db.prepare(`UPDATE positions SET live_watch = ?1 ${where}`).bind(JSON.stringify(r.state), ...key));
        }
        if (row.activity_token) {
          const dec = d.decideOdds(prev, next, row.last_sent_at, t);
          if (!dec) continue;
          cands.push({ rank: dec.priority === 10 ? 2 : 3, at: row.last_sent_at, run: async () => {
            const alert = dec.alert ? d.positionAlert(row.title, next.odds) : null;
            const r = await apns.device({ env: row.env, bundle: row.bundle, token: row.activity_token, payload: d.update(next, t, alert), priority: dec.priority });
            if (r.status === 200) {
              stats.device++;
              writes.push(db.prepare(`UPDATE positions SET last_body = ?1, last_sent_at = ?6 ${where}`).bind(JSON.stringify(next), ...key, t));
            } else if (deadToken(r)) {
              stats.dead++;
              writes.push(db.prepare(`UPDATE positions SET activity_token = NULL, last_body = ?1 ${where}`).bind(JSON.stringify(next), ...key));
            } else stats.failed++;
          } });
        } else if (d.shouldStart(prev?.level, next.level, row.last_start_at, t)) {
          cands.push({ rank: 2, at: row.last_sent_at, run: async () => {
            const payload = d.start(next, t, 'PositionActivity', { scope: row.network + ':' + row.address, position: row.position, symbol: row.asset }, { 'input-push-token': 1 }, d.positionAlert(row.title, next.odds));
            const r = await apns.device({ env: row.env, bundle: row.bundle, token: row.start_token, payload, priority: 10 });
            if (r.status === 200) {
              stats.start++;
              writes.push(db.prepare(`UPDATE positions SET last_body = ?1, last_start_at = ?6, last_sent_at = ?6 ${where}`).bind(JSON.stringify(next), ...key, t));
            } else if (deadToken(r)) {
              stats.dead++;
              writes.push(db.prepare('UPDATE positions SET start_token = NULL WHERE network = ?1 AND address = ?2 AND position = ?3 AND device = ?4').bind(...key));
            } else stats.failed++;
          } });
        } else if (!prev || prev.level !== next.level) {
          writes.push(db.prepare(`UPDATE positions SET last_body = ?1 ${where}`).bind(JSON.stringify(next), ...key));
        }
      }
    }

    const cap = Math.max(0, Math.min(Number(env.MAX_PUSHES_PER_RUN) || 40, SUBREQUESTS - SUBREQUEST_MARGIN - used.n - d1.n - 1));
    cands.sort((x, y) => x.rank - y.rank || x.at - y.at);
    stats.skipped = Math.max(0, cands.length - cap);
    await pool(cands.slice(0, cap), FAN_OUT, async (c) => {
      try {
        await c.run();
      } catch (e) {
        stats.failed++;
        console.warn(`push ${e?.name ?? 'error'} ${String(e?.message ?? '').slice(0, 80)}`);
      }
    });
    if (writes.length) await db.batch(writes);
    stats.fetches = used.n;
    stats.d1 = d1.n + (writes.length ? 1 : 0);
    console.log(`tick odds=${!!odds} crowding=${!!crowding} flow=${!!flow} ${JSON.stringify(stats)}`);
    return stats;
  }

  return {
    fetch: (request, env) =>
      handle(request, env).catch((e) => {
        console.warn(`handler ${e?.name ?? 'error'}`);
        return reply({ status: 'error' }, 500);
      }),
    scheduled: (event, env, ctx) => ctx.waitUntil(tick(env)),
    tick,
  };
}

const app = createApp();
export default { fetch: app.fetch, scheduled: app.scheduled };
