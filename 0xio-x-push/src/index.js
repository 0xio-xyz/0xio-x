import { deadToken, makeApns } from './apns.js';
import * as d from './decide.js';
import { jwksCache, verifyPrivyToken } from './jwt.js';
import { LEVERAGES, SIDES } from './odds.js';

const MAX_BODY = 2048;
const MAX_POSITIONS_PER_USER = 20;
const FAN_OUT = 6;
const SUBREQUESTS = 50;
const SUBREQUEST_MARGIN = 4;
const HEADERS = { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' };
const reply = (body, code = 200, extra) => new Response(JSON.stringify(body), { status: code, headers: extra ? { ...HEADERS, ...extra } : HEADERS });

const SOLANA = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
const DEVICE = /^[A-Za-z0-9-]{8,64}$/;
const TOKEN = /^[0-9a-fA-F]{32,256}$/;
const POSITION = /^[A-Za-z0-9:_.-]{1,64}$/;
const BUNDLE = /^[A-Za-z0-9.-]{1,100}$/;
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

  async function register(db, sub, b, t) {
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
    if (b.kind === 'all') {
      const r = await db.batch([
        db.prepare('DELETE FROM positions WHERE user_id = ?1 AND device = ?2').bind(sub, b.device),
        db.prepare('DELETE FROM markets WHERE user_id = ?1 AND device = ?2').bind(sub, b.device),
      ]);
      return { status: 'ok', removed: r[0].meta.changes + r[1].meta.changes };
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
    if (url.pathname === '/health') return reply({ status: 'ok', apns: /^[A-Z0-9]{10}$/.test(env.APNS_KEY_ID ?? '') && !!env.APNS_KEY_P8, time: t });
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
        const r = await register(env.DB, u.sub, b, t);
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

  // Free plan: 50 subrequests per invocation, D1 calls included (a batch is one). Feeds, D1 and pushes share them, with a margin for an APNs token retry.
  async function tick(env) {
    const t = now();
    const db = env.DB, apns = apnsOf(env);
    const stats = { broadcast: 0, device: 0, start: 0, dead: 0, failed: 0, skipped: 0, fetches: 0 };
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

    if (odds?.assets) {
      const { results: rows } = await db.prepare('SELECT * FROM positions WHERE activity_token IS NOT NULL OR start_token IS NOT NULL').all();
      for (const row of rows) {
        const a = odds.assets[row.asset];
        if (!a) continue;
        const prev = row.last_body ? JSON.parse(row.last_body) : null;
        const next = d.positionState(row, a, prev, t);
        if (!next) continue;
        const key = [row.network, row.address, row.position, row.device];
        const where = 'WHERE network = ?2 AND address = ?3 AND position = ?4 AND device = ?5';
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
