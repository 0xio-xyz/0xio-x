import { generateCode, normalizeCode, isCode, formatCode } from './codes.js';
import { verifyPrivyToken, jwksCache } from './jwt.js';
import { limiter } from './limits.js';
import pkg from '../package.json' with { type: 'json' };

export const ROOT = 'root';
export const CODES_PER_USER = 3;
const MAX_BODY = 1024;

const HEADERS = { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' };
const reply = (body, code = 200, extra) => new Response(JSON.stringify(body), { status: code, headers: extra ? { ...HEADERS, ...extra } : HEADERS });
const limited = (retry) => reply({ status: 'limited' }, 429, { 'retry-after': String(Math.max(1, retry)) });

const NAME_BAD = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u;
const SOLANA = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;

export const isAddress = (v) => typeof v === 'string' && SOLANA.test(v);

export function stateOf(row, sub, now) {
  if (!row || row.owner_user === sub) return 'invalid';
  if (row.status === 'revoked') return 'revoked';
  if (!row.multi && row.used_by) return 'used';
  if (row.expires_at !== null && row.expires_at <= now) return 'expired';
  return 'ok';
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

async function digest(s) {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
}

async function sameSecret(a, b) {
  const [x, y] = await Promise.all([digest(a), digest(b)]);
  let d = 0;
  for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i];
  return d === 0;
}

function freshCodes(random, n) {
  const set = new Set();
  while (set.size < n) set.add(generateCode(random));
  return [...set];
}

export function createApp({ now = () => Math.floor(Date.now() / 1000), keysFor = jwksCache(), random } = {}) {
  const appIds = (env) => [env.PRIVY_APP_ID_PROD, env.PRIVY_APP_ID_DEV].filter((v) => typeof v === 'string' && v.length > 0);

  const inviter = async (db, owner) => {
    if (owner === ROOT) return { team: true };
    const u = await db.prepare('SELECT address FROM users WHERE user_id = ?1').bind(owner).first();
    return { address: u?.address ?? null };
  };

  const getCode = (db, code) => db.prepare('SELECT code, owner_user, status, expires_at, used_by, multi FROM codes WHERE code = ?1').bind(code).first();

  async function check(db, env, sub, code, t) {
    if (!isCode(code)) return { status: 'invalid' };
    const row = await getCode(db, code);
    const st = stateOf(row, sub, t);
    if (st !== 'ok') return { status: st };
    return { status: 'ok', invited_by: await inviter(db, row.owner_user) };
  }

  async function redeem(db, env, sub, code, t, address) {
    for (let attempt = 0; attempt < 3; attempt++) {
      const me = await db.prepare('SELECT invited_by_user FROM users WHERE user_id = ?1').bind(sub).first();
      if (me) {
        await db.prepare('UPDATE users SET address = ?2 WHERE user_id = ?1 AND address IS NULL').bind(sub, address).run();
        return { status: 'ok', invited_by: await inviter(db, me.invited_by_user) };
      }
      if (!isCode(code)) return { status: 'invalid' };
      const row = await getCode(db, code);
      const st = stateOf(row, sub, t);
      if (st !== 'ok') return { status: st };
      const via = row.multi ? `${code}#${sub}` : code;
      const mint = freshCodes(random, CODES_PER_USER).map((c) =>
        db.prepare("INSERT INTO codes (code, owner_user, created_at, status) SELECT ?1, ?2, ?3, 'active' WHERE EXISTS (SELECT 1 FROM users WHERE user_id = ?2 AND invited_by_code = ?4)").bind(c, sub, t, via),
      );
      const claim = row.multi
        ? [
            db.prepare("INSERT INTO users (user_id, invited_by_user, invited_by_code, joined_at, address) SELECT ?1, owner_user, ?5, ?2, ?4 FROM codes WHERE code = ?3 AND multi = 1 AND status = 'active' AND expires_at > ?2 AND owner_user <> ?1").bind(sub, t, code, address, via),
            db.prepare('UPDATE codes SET uses = uses + 1 WHERE code = ?1 AND EXISTS (SELECT 1 FROM users WHERE user_id = ?2 AND invited_by_code = ?3)').bind(code, sub, via),
          ]
        : null;
      let res;
      try {
        res = claim ? await db.batch([...claim, ...mint]) : await db.batch([
          db.prepare("UPDATE codes SET used_by = ?1, used_at = ?2 WHERE code = ?3 AND status = 'active' AND used_by IS NULL AND (expires_at IS NULL OR expires_at > ?2) AND owner_user <> ?1").bind(sub, t, code),
          db.prepare('INSERT INTO users (user_id, invited_by_user, invited_by_code, joined_at, address) SELECT ?1, owner_user, code, ?2, ?4 FROM codes WHERE code = ?3 AND used_by = ?1').bind(sub, t, code, address),
          ...mint,
        ]);
      } catch {
        continue;
      }
      if (res[0].meta.changes === 1) return { status: 'ok', invited_by: await inviter(db, row.owner_user) };
    }
    const me = await db.prepare('SELECT invited_by_user FROM users WHERE user_id = ?1').bind(sub).first();
    if (me) return { status: 'ok', invited_by: await inviter(db, me.invited_by_user) };
    const st = stateOf(await getCode(db, code), sub, t);
    return { status: st === 'ok' ? 'used' : st };
  }

  async function me(db, env, sub, t) {
    const u = await db.prepare('SELECT invited_by_user, address, joined_at FROM users WHERE user_id = ?1').bind(sub).first();
    if (!u) return { status: 'ok', joined: false, joined_at: null, invited_by: null, address: null, codes: [] };
    const { results } = await db
      .prepare('SELECT c.code, c.status, c.expires_at, c.used_by, c.used_at, u.address FROM codes c LEFT JOIN users u ON u.user_id = c.used_by WHERE c.owner_user = ?1 ORDER BY c.created_at, c.code')
      .bind(sub)
      .all();
    return {
      status: 'ok',
      joined: true,
      joined_at: u.joined_at,
      invited_by: await inviter(db, u.invited_by_user),
      address: u.address,
      codes: results.map((c) => ({
        code: formatCode(c.code),
        state: c.status === 'revoked' ? 'revoked' : c.used_by ? 'used' : c.expires_at !== null && c.expires_at <= t ? 'expired' : 'available',
        expires_at: c.expires_at,
        used_at: c.used_at,
        used_by: c.used_by ? { address: c.address ?? null } : null,
      })),
    };
  }

  async function admin(request, env, db, lim, ip, t, path) {
    if (!env.ADMIN_TOKEN) return reply({ status: 'unavailable' }, 503);
    const wait = await lim.ipBlocked(ip, t);
    if (wait) return limited(wait);
    const auth = request.headers.get('authorization') || '';
    if (!auth.startsWith('Bearer ') || !(await sameSecret(auth.slice(7), env.ADMIN_TOKEN))) {
      await lim.fail(null, ip, t);
      return reply({ status: 'unauthorized' }, 401);
    }
    if (path === '/admin/stats') {
      if (request.method !== 'GET') return reply({ status: 'method_not_allowed' }, 405, { allow: 'GET' });
      const s = await db
        .prepare(
          `SELECT (SELECT COUNT(*) FROM users) AS users,
            (SELECT COUNT(*) FROM codes) AS codes,
            (SELECT COUNT(*) FROM codes WHERE status = 'active' AND used_by IS NULL AND (expires_at IS NULL OR expires_at > ?1)) AS available,
            (SELECT COUNT(*) FROM codes WHERE used_by IS NOT NULL) AS used,
            (SELECT COUNT(*) FROM codes WHERE status = 'revoked') AS revoked,
            (SELECT COUNT(*) FROM codes WHERE status = 'active' AND used_by IS NULL AND expires_at IS NOT NULL AND expires_at <= ?1) AS expired,
            (SELECT COUNT(*) FROM codes WHERE owner_user = ?2) AS root_codes,
            (SELECT COUNT(*) FROM codes WHERE owner_user = ?2 AND used_by IS NOT NULL) AS root_used`,
        )
        .bind(t, ROOT)
        .first();
      return reply({ status: 'ok', users: s.users, codes: { total: s.codes, available: s.available, used: s.used, revoked: s.revoked, expired: s.expired }, root: { total: s.root_codes, used: s.root_used } });
    }
    if (request.method !== 'POST') return reply({ status: 'method_not_allowed' }, 405, { allow: 'POST' });
    const body = await readJson(request);
    if (!body) return reply({ status: 'bad_request' }, 400);
    if (path === '/admin/root-codes') {
      const count = body.count;
      const note = body.note ?? null;
      const days = body.expires_days ?? null;
      const multi = body.multi === true;
      if (!Number.isInteger(count) || count < 1 || count > 50) return reply({ status: 'bad_request' }, 400);
      if (multi && (count !== 1 || days === null)) return reply({ status: 'bad_request' }, 400);
      if (note !== null && (typeof note !== 'string' || note.length > 64 || NAME_BAD.test(note))) return reply({ status: 'bad_request' }, 400);
      if (days !== null && (!Number.isInteger(days) || days < 1 || days > 365)) return reply({ status: 'bad_request' }, 400);
      const codes = freshCodes(random, count);
      const exp = days === null ? null : t + days * 86400;
      await db.batch(codes.map((c) => db.prepare("INSERT INTO codes (code, owner_user, created_at, status, expires_at, note, multi) VALUES (?1, ?2, ?3, 'active', ?4, ?5, ?6)").bind(c, ROOT, t, exp, note, multi ? 1 : 0)));
      return reply({ status: 'ok', codes: codes.map(formatCode), expires_at: exp, multi });
    }
    if (path === '/admin/revoke') {
      const code = normalizeCode(body.code);
      if (!isCode(code)) return reply({ status: 'invalid' });
      const r = await db.prepare("UPDATE codes SET status = 'revoked' WHERE code = ?1 AND status = 'active' AND (multi = 1 OR used_by IS NULL)").bind(code).run();
      if (r.meta.changes === 1) return reply({ status: 'ok' });
      const row = await getCode(db, code);
      return reply({ status: !row ? 'invalid' : row.status === 'revoked' ? 'revoked' : 'used' });
    }
    return reply({ status: 'not_found' }, 404);
  }

  async function handle(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;
    if (path === '/health') return request.method === 'GET' || request.method === 'HEAD' ? reply({ status: 'ok', version: pkg.version }) : reply({ status: 'method_not_allowed' }, 405, { allow: 'GET' });
    if (path === '/v1/gate') return request.method === 'GET' || request.method === 'HEAD' ? reply({ required: env.INVITES_REQUIRED !== 'false' }, 200, { 'cache-control': 'public, max-age=60' }) : reply({ status: 'method_not_allowed' }, 405, { allow: 'GET' });
    const routes = { '/v1/redeem': 'POST', '/v1/check': 'POST', '/v1/me': 'GET', '/admin/root-codes': 'POST', '/admin/revoke': 'POST', '/admin/stats': 'GET' };
    if (path === '/v1/profile') return reply({ status: 'gone' }, 410);
    if (!routes[path]) return reply({ status: 'not_found' }, 404);
    const db = env.DB;
    const t = now();
    const ip = request.headers.get('cf-connecting-ip') || 'unknown';
    if (!env.RATE_SALT) throw new Error('RATE_SALT missing');
    const lim = limiter(db, env.RATE_SALT);
    const over = await lim.hit(ip, t);
    if (Math.random() < 0.05) ctx?.waitUntil?.(lim.sweep(t));
    if (over) return limited(over);
    if (path.startsWith('/admin/')) return admin(request, env, db, lim, ip, t, path);
    if (request.method !== routes[path]) return reply({ status: 'method_not_allowed' }, 405, { allow: routes[path] });

    const auth = request.headers.get('authorization') || '';
    const user = auth.startsWith('Bearer ') ? await verifyPrivyToken(auth.slice(7).trim(), { appIds: appIds(env), keysFor, now: t }) : null;
    if (!user) return reply({ status: 'unauthorized' }, 401, { 'www-authenticate': 'Bearer' });
    const sub = user.sub;

    if (path === '/v1/me') return reply(await me(db, env, sub, t));

    const body = await readJson(request);
    if (!body) return reply({ status: 'bad_request' }, 400);
    let address = null;
    if (path === '/v1/redeem') {
      if (!isAddress(body.address)) return reply({ status: 'invalid_address' }, 400);
      if (user.wallets && !user.wallets.has(body.address)) return reply({ status: 'wrong_address' }, 403);
      address = body.address;
    }

    const wait = await lim.blocked(sub, ip, t);
    if (wait) return limited(wait);
    const code = normalizeCode(body.code);
    const out = path === '/v1/redeem' ? await redeem(db, env, sub, code, t, address) : await check(db, env, sub, code, t);
    if (out.status !== 'ok') await lim.fail(sub, ip, t);
    return reply(out);
  }

  return {
    async fetch(request, env, ctx) {
      try {
        return await handle(request, env, ctx);
      } catch {
        return reply({ status: 'error' }, 500);
      }
    },
  };
}

export default createApp();
