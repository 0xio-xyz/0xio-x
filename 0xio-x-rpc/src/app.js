import pkg from '../package.json' with { type: 'json' };
import { makeLimiter } from './ratelimit.js';
import { createWorld } from './world.js';
import { kaminoList, lendMarket, marketLabel, pickMarkets, supplyUsd } from './kamino.js';
import { MARKET_SIZE, SORTS, STATUSES, b58encode, compact, decodeMarket, fromBase64, mintSupply, ordered, page, statusOf, tokenAmount } from './markets.js';

export const NETWORKS = { mainnet: 'RPC_URL_MAINNET', devnet: 'RPC_URL_DEVNET' };
export const BACKUPS = { mainnet: { EU: 'RPC_URL_MAINNET_2', AS: 'RPC_URL_MAINNET_3', NA: 'RPC_URL_MAINNET_4' } };
const NEAREST = { EU: ['EU', 'NA', 'AS'], AF: ['EU', 'AS', 'NA'], AS: ['AS', 'EU', 'NA'], OC: ['AS', 'NA', 'EU'], NA: ['NA', 'EU', 'AS'], SA: ['NA', 'EU', 'AS'] };
const BULK = new Set(['getProgramAccounts', 'getSignaturesForAddress', 'getTransaction']);
const COOLDOWN_MS = 30 * 1000;
const MAX_BODY = 64 * 1024;
const MAX_BATCH = 10;
const MAX_TX_BYTES = 1232;
const MAX_KEYS = 100;
const MAX_SIGNATURES = 256;
const MAX_FEE_KEYS = 128;
const MAX_HISTORY = 50;
const BOOK_TTL_MS = 1000;
const BOOK_DEPTH = 20;
const GPA_TTL_MS = 15 * 1000;
const GPA_ENTRIES = 500;
const TIMEOUT_MS = 8000;
const TOKEN_PROGRAM = 'TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA';
const RESERVE_SIZE = 8624;
const MAX_LEND_MARKETS = 8;
const MAX_RESERVES = 64;
const LEND_TTL_MS = 5 * 60 * 1000;
const LEND_LIST_TTL_MS = 6 * 3600 * 1000;
const LEND_CANDIDATES = 32;
const LEND_FANOUT = 4;
const PAGE = 20;
const LOCAL_ORIGIN = /^http:\/\/(localhost|127\.0\.0\.1)(:\d{1,5})?$/;
const MAX_PAGE = 50;
const MAX_ACCOUNTS = 100;
const METHODS = new Set([
  'getAccountInfo',
  'getMultipleAccounts',
  'getProgramAccounts',
  'getTokenAccountsByOwner',
  'getBalance',
  'getLatestBlockhash',
  'getBlockHeight',
  'simulateTransaction',
  'sendTransaction',
  'getSignatureStatuses',
  'getRecentPrioritizationFees',
  'getSignaturesForAddress',
  'getTransaction',
]);
const B58 = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
const B58_INDEX = Object.fromEntries([...B58].map((c, i) => [c, i]));

function json(body, status = 200, extra = {}) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...extra } });
}

const rpcError = (id, code, message) => ({ jsonrpc: '2.0', error: { code, message }, id });

export function base58Length(s) {
  const bytes = [];
  for (const c of s) {
    let carry = B58_INDEX[c];
    if (carry === undefined) return null;
    for (let i = 0; i < bytes.length; i++) {
      carry += bytes[i] * 58;
      bytes[i] = carry & 0xff;
      carry >>= 8;
    }
    while (carry > 0) {
      bytes.push(carry & 0xff);
      carry >>= 8;
    }
  }
  let zeros = 0;
  while (s[zeros] === '1') zeros++;
  return zeros + bytes.length;
}

export function base64Length(s) {
  if (s.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(s)) return null;
  return (s.length / 4) * 3 - (s.endsWith('==') ? 2 : s.endsWith('=') ? 1 : 0);
}

function txProblem(params) {
  const tx = params?.[0];
  const encoding = params?.[1]?.encoding ?? 'base58';
  if (typeof tx !== 'string' || tx.length === 0) return 'invalid transaction';
  if (encoding !== 'base58' && encoding !== 'base64') return 'invalid encoding';
  if (tx.length > 2 * MAX_TX_BYTES) return 'transaction too large';
  const n = encoding === 'base64' ? base64Length(tx) : base58Length(tx);
  if (n === null || n === 0) return 'invalid transaction';
  if (n > MAX_TX_BYTES) return 'transaction too large';
  return null;
}

async function readBody(request) {
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > MAX_BODY) {
      await reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let o = 0;
  for (const c of chunks) {
    out.set(c, o);
    o += c.byteLength;
  }
  return new TextDecoder().decode(out);
}

export function createApp({ env, fetchImpl = fetch, now = Date.now, sockets }) {
  const limiter = makeLimiter({ binding: env?.IP_LIMIT, perMinute: Number(env?.RATE_LIMIT_PER_MINUTE) || 120, now });
  const sendLimiter = makeLimiter({ binding: null, perMinute: Number(env?.SEND_PER_MINUTE) || 10, now });
  const programs = new Set(String(env?.GPA_PROGRAMS ?? '').split(',').map((s) => s.trim()).filter(Boolean));
  const ownerPrograms = new Map(
    String(env?.GPA_OWNER_PROGRAMS ?? '')
      .split(',')
      .map((s) => s.trim().split(':'))
      .filter(([p, o]) => base58Length(p ?? '') === 32 && /^\d{1,4}$/.test(o ?? ''))
      .map(([p, o]) => [p, Number(o)]),
  );
  const gpa = new Map();
  const lendCache = new Map();
  const world = createWorld({ env, fetchImpl, now, limiter, sendLimiter, json, sockets, account: (a) => upstream('mainnet', 'getAccountInfo', [a, { encoding: 'base64', commitment: 'confirmed' }]) });

  const urlOf = (name) => (typeof env?.[name] === 'string' && env[name].length > 0 ? env[name] : null);
  const backups = (net, continent) =>
    (NEAREST[continent] ?? NEAREST.EU).map((region) => ({ name: `backup-${region.toLowerCase()}`, url: urlOf(BACKUPS[net]?.[region]) })).filter((r) => r.url);
  const upstreamUrl = (net) => urlOf(NETWORKS[net]) ?? backups(net)[0]?.url ?? null;
  const down = new Map();

  function routes(net, methods, continent) {
    const main = [{ name: 'primary', url: urlOf(NETWORKS[net]) }].filter((r) => r.url);
    const alt = backups(net, continent);
    const all = methods.length > 0 && methods.every((m) => BULK.has(m)) ? [...alt, ...main] : [...main, ...alt];
    const live = all.filter((r) => !((down.get(r.url) ?? 0) > now()));
    return [...live, ...all.filter((r) => !live.includes(r))];
  }

  async function post(net, methods, body, continent) {
    let last = null;
    for (const r of routes(net, methods, continent)) {
      try {
        const res = await fetchImpl(r.url, {
          method: 'POST',
          headers: { 'content-type': 'application/json', accept: 'application/json' },
          body,
          signal: AbortSignal.timeout(TIMEOUT_MS),
        });
        if (res.status !== 429 && res.status < 500) return res;
        down.set(r.url, now() + COOLDOWN_MS);
        console.warn(`upstream ${net} ${r.name} ${res.status}`);
        last = res;
      } catch (e) {
        down.set(r.url, now() + COOLDOWN_MS);
        console.warn(`upstream ${net} ${r.name} ${e?.name ?? 'error'}`);
      }
    }
    return last;
  }

  function gpaGet(key) {
    const e = gpa.get(key);
    if (!e) return null;
    if (now() - e.at >= GPA_TTL_MS) {
      gpa.delete(key);
      return null;
    }
    return e;
  }

  function gpaPut(key, value) {
    if (gpa.size >= GPA_ENTRIES) {
      for (const [k, e] of gpa) if (now() - e.at >= GPA_TTL_MS) gpa.delete(k);
      if (gpa.size >= GPA_ENTRIES) gpa.clear();
    }
    gpa.set(key, { at: now(), value });
  }

  function ownerScoped(params) {
    const offset = ownerPrograms.get(params[0]);
    const opts = params[1];
    if (offset === undefined || !opts || typeof opts !== 'object' || opts.encoding !== 'base64') return false;
    if (Object.keys(opts).some((k) => !['encoding', 'commitment', 'filters', 'dataSlice'].includes(k))) return false;
    const filters = opts.filters;
    if (!Array.isArray(filters) || filters.length < 1 || filters.length > 2) return false;
    const owner = filters.filter(
      (f) => f?.memcmp?.offset === offset && Object.keys(f).length === 1 && base58Length(String(f.memcmp.bytes ?? '')) === 32 && Object.keys(f.memcmp).every((k) => k === 'offset' || k === 'bytes'),
    );
    const sized = filters.filter((f) => Number.isInteger(f?.dataSize) && Object.keys(f).length === 1);
    return owner.length === 1 && owner.length + sized.length === filters.length;
  }

  function check(item) {
    if (!item || typeof item !== 'object' || Array.isArray(item)) return { error: rpcError(null, -32600, 'invalid request') };
    const id = typeof item.id === 'string' || typeof item.id === 'number' ? item.id : null;
    if (item.jsonrpc !== '2.0' || typeof item.method !== 'string') return { error: rpcError(id, -32600, 'invalid request') };
    if (item.params !== undefined && !Array.isArray(item.params)) return { error: rpcError(id, -32602, 'invalid params') };
    const { method } = item;
    const params = item.params ?? [];
    if (!METHODS.has(method)) return { error: rpcError(id, -32601, 'method not allowed') };
    if (method === 'getMultipleAccounts' && (!Array.isArray(params[0]) || params[0].length > MAX_KEYS)) return { error: rpcError(id, -32602, `at most ${MAX_KEYS} keys`) };
    if (method === 'getSignatureStatuses' && (!Array.isArray(params[0]) || params[0].length > MAX_SIGNATURES)) return { error: rpcError(id, -32602, `at most ${MAX_SIGNATURES} signatures`) };
    if (method === 'getSignaturesForAddress' && (base58Length(params[0] ?? '') !== 32 || !(Number.isInteger(params[1]?.limit) && params[1].limit >= 1 && params[1].limit <= MAX_HISTORY))) return { error: rpcError(id, -32602, `address and limit 1 to ${MAX_HISTORY}`) };
    if (method === 'getTransaction' && (typeof params[0] !== 'string' || base58Length(params[0]) !== 64)) return { error: rpcError(id, -32602, 'invalid signature') };
    if (method === 'getRecentPrioritizationFees' && params[0] !== undefined && (!Array.isArray(params[0]) || params[0].length > MAX_FEE_KEYS)) return { error: rpcError(id, -32602, `at most ${MAX_FEE_KEYS} accounts`) };
    if (method === 'getProgramAccounts' && !programs.has(params[0]) && !ownerScoped(params)) return { error: rpcError(id, -32602, 'program not allowed') };
    if (method === 'sendTransaction' || method === 'simulateTransaction') {
      const problem = txProblem(params);
      if (problem) return { error: rpcError(id, -32602, problem) };
    }
    return { id, method, params };
  }

  async function forward(net, items, continent) {
    const body = items.map((it, i) => ({ jsonrpc: '2.0', id: i, method: it.method, params: it.params }));
    const label = [...new Set(items.map((it) => it.method))].join(',');
    let data;
    const res = await post(net, items.map((it) => it.method), JSON.stringify(body.length === 1 ? body[0] : body), continent);
    if (!res) {
      console.warn(`upstream ${net} unreachable ${items.length} ${label}`);
      return null;
    }
    try {
      data = await res.json();
    } catch {
      console.warn(`upstream ${net} ${res.status} not json ${items.length} ${label}`);
      return null;
    }
    if (!res.ok) console.warn(`upstream ${net} ${res.status} ${items.length} ${label}`);
    if (!data || typeof data !== 'object') return null;
    if (!Array.isArray(data) && body.length > 1 && 'result' in data) return null;
    return body.map((b, i) => {
      const r = Array.isArray(data) ? data.find((x) => x && typeof x === 'object' && x.id === b.id) : data;
      if (!r || typeof r !== 'object' || Array.isArray(r)) return rpcError(items[i].id, -32603, 'upstream');
      const out = { jsonrpc: '2.0', id: items[i].id };
      if ('result' in r) out.result = r.result;
      else out.error = r.error && typeof r.error === 'object' ? r.error : { code: -32603, message: 'upstream' };
      return out;
    });
  }

  async function rpc(request, net) {
    if (!upstreamUrl(net)) return json({ error: 'unavailable' }, 503);
    if (!/^application\/json(\s*;|$)/i.test(request.headers.get('content-type') ?? '')) return json({ error: 'unsupported media type' }, 415);
    if (Number(request.headers.get('content-length')) > MAX_BODY) return json({ error: 'too large' }, 413);
    const text = await readBody(request);
    if (text === null) return json({ error: 'too large' }, 413);
    const ip = request.headers.get('cf-connecting-ip') ?? 'unknown';
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch {
      const gate = await limiter.check(ip);
      if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
      return json(rpcError(null, -32700, 'parse error'));
    }
    const batch = Array.isArray(parsed);
    const raw = batch ? parsed : [parsed];
    if (batch && raw.length === 0) return json(rpcError(null, -32600, 'invalid request'));
    if (raw.length > MAX_BATCH) return json(rpcError(null, -32600, `batch of at most ${MAX_BATCH}`), 400);

    const gate = await limiter.check(ip, raw.length);
    if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
    const checked = raw.map(check);
    const sends = checked.filter((c) => c.method === 'sendTransaction').length;
    if (sends) {
      const s = await sendLimiter.check(ip, sends);
      if (!s.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(s.retryAfter) });
    }

    const out = new Array(checked.length);
    const pending = [];
    let gpaAge = null;
    checked.forEach((c, i) => {
      if (c.error) {
        out[i] = c.error;
        return;
      }
      if (c.method === 'getProgramAccounts') {
        c.key = `${net}:${JSON.stringify(c.params)}`;
        const hit = gpaGet(c.key);
        if (hit) {
          out[i] = { jsonrpc: '2.0', result: hit.value, id: c.id };
          gpaAge = Math.max(gpaAge ?? 0, now() - hit.at);
          return;
        }
      }
      pending.push(i);
    });

    if (pending.length) {
      const answers = await forward(net, pending.map((i) => checked[i]), request.cf?.continent);
      if (!answers) return json({ error: 'upstream' }, 502);
      pending.forEach((i, k) => {
        out[i] = answers[k];
        const c = checked[i];
        if (c.key && 'result' in answers[k]) {
          gpaPut(c.key, answers[k].result);
          gpaAge = Math.max(gpaAge ?? 0, 0);
        }
      });
    }

    const onlyGpa = checked.every((c, i) => c.method === 'getProgramAccounts' && 'result' in out[i]);
    const extra = onlyGpa && gpaAge !== null ? { 'cache-control': `private, max-age=${Math.max(1, Math.floor((GPA_TTL_MS - gpaAge) / 1000))}` } : {};
    return json(batch ? out : out[0], 200, extra);
  }

  function predictConfig(net) {
    const v = (name) => String(env?.[`${name}_${net.toUpperCase()}`] ?? env?.[name] ?? '').trim();
    const program = v('PREDICT_PROGRAM');
    const wallet = v('FEE_WALLET');
    const bps = v('FEE_BPS');
    if (base58Length(program) !== 32 || base58Length(wallet) !== 32 || !/^\d{1,3}$/.test(bps) || Number(bps) > 100) return null;
    return { network: net, program, fee_wallet: wallet, fee_bps: Number(bps) };
  }

  async function upstream(net, method, params) {
    try {
      const res = await post(net, [method], JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }));
      if (!res) return null;
      const data = await res.json();
      return data && typeof data === 'object' && 'result' in data ? data.result : null;
    } catch (e) {
      console.warn(`upstream ${net} ${e?.name ?? 'error'} ${method}`);
      return null;
    }
  }

  async function allMarkets(net, program) {
    const key = `${net}:markets:${program}`;
    const hit = gpaGet(key);
    if (hit) return hit.value;
    const r = await upstream(net, 'getProgramAccounts', [program, { encoding: 'base64', commitment: 'confirmed', filters: [{ dataSize: MARKET_SIZE }] }]);
    if (!Array.isArray(r)) return null;
    const list = [];
    for (const e of r) {
      const b = e?.account?.data?.[0];
      if (typeof e?.pubkey !== 'string' || typeof b !== 'string') continue;
      const m = decodeMarket(e.pubkey, fromBase64(b));
      if (m) list.push(m);
    }
    gpaPut(key, list);
    return list;
  }

  async function markets(url, net) {
    const program = predictConfig(net)?.program;
    if (!program || !upstreamUrl(net)) return json({ error: 'unavailable' }, 503);
    const q = url.searchParams;
    const cursor = q.get('cursor');
    const wallet = q.get('wallet');
    const status = q.get('status') ?? 'open';
    const sort = q.get('sort') ?? 'ending';
    if (cursor !== null && !/^\d{1,12}\.[1-9A-HJ-NP-Za-km-z]{32,44}$/.test(cursor)) return json({ error: 'bad cursor' }, 400);
    if (wallet !== null && base58Length(wallet) !== 32) return json({ error: 'bad wallet' }, 400);
    if (!STATUSES.includes(status)) return json({ error: 'bad status' }, 400);
    if (!SORTS.includes(sort)) return json({ error: 'bad sort' }, 400);
    const limit = Math.min(MAX_PAGE, Math.max(1, Number.parseInt(q.get('limit') ?? '', 10) || PAGE));
    const all = await allMarkets(net, program);
    if (!all) return json({ error: 'upstream' }, 502);
    const t = Math.floor(now() / 1000);
    const open = ordered(all.filter((m) => { const s = statusOf(m, t); return s !== null && (status === 'all' || s === status); }), sort);
    const { items, next } = page(open, cursor, limit, sort);
    let held = [];
    if (wallet && !cursor) {
      const r = await upstream(net, 'getTokenAccountsByOwner', [wallet, { programId: TOKEN_PROGRAM }, { encoding: 'base64', commitment: 'confirmed' }]);
      if (!Array.isArray(r?.value)) held = null;
      else {
        const mints = new Set();
        for (const a of r.value) {
          const b = a?.account?.data?.[0];
          if (typeof b !== 'string') continue;
          const d = fromBase64(b);
          if (d.length >= 72 && tokenAmount(d) > 0n) mints.add(b58encode(d.subarray(0, 32)));
        }
        const live = new Set(open.map((m) => m.address));
        held = all.filter((m) => !live.has(m.address) && (mints.has(m.yes_mint) || mints.has(m.no_mint))).slice(0, MAX_PAGE);
      }
    }
    const shown = [...items, ...(held ?? [])];
    const pools = new Map();
    const supplies = new Map();
    const keys = shown.flatMap((m) => [m.vault, m.yes_mint, m.no_mint]);
    for (let i = 0; i < keys.length; i += MAX_ACCOUNTS) {
      const chunk = keys.slice(i, i + MAX_ACCOUNTS);
      const r = await upstream(net, 'getMultipleAccounts', [chunk, { encoding: 'base64', commitment: 'confirmed' }]);
      (r?.value ?? []).forEach((a, j) => {
        const b = a?.data?.[0];
        if (typeof b !== 'string') return;
        const k = i + j, m = shown[Math.floor(k / 3)], d = fromBase64(b), s = supplies.get(m.address) ?? {};
        if (k % 3 === 0) pools.set(m.address, tokenAmount(d));
        else if (k % 3 === 1) supplies.set(m.address, { ...s, yes: mintSupply(d) });
        else supplies.set(m.address, { ...s, no: mintSupply(d) });
      });
    }
    const out = (m) => compact(m, pools.get(m.address) ?? 0n, supplies.get(m.address));
    return json({ network: net, status, sort, markets: items.map(out), held: held && held.map(out), next }, 200, { 'cache-control': 'private, max-age=15' });
  }

  function lendConfig(net) {
    const v = (name) => String(env?.[`${name}_${net.toUpperCase()}`] ?? env?.[name] ?? '').trim();
    const program = v('LEND_PROGRAM');
    const referrer = v('FEE_WALLET');
    const markets = v('LEND_MARKETS').split(',').map((m) => m.trim()).filter(Boolean);
    if (base58Length(program) !== 32 || base58Length(referrer) !== 32) return null;
    if (markets.length === 0 || markets.length > MAX_LEND_MARKETS || markets.some((m) => base58Length(m) !== 32)) return null;
    const blocked = new Set((v('LEND_BLOCKED_COUNTRIES') || 'US').split(',').map((c) => c.trim().toUpperCase()).filter(Boolean));
    const list = v('LEND_LIST_URL'), metrics = v('LEND_METRICS_URL');
    const discover = /^https:\/\/[^/?#]+\//.test(list) && /^https:\/\/[^/?#]+\/.*\{market\}/.test(metrics) ? { list, metrics } : null;
    const limit = Math.min(MAX_LEND_MARKETS, Math.max(1, Number(v('LEND_MARKET_LIMIT')) || MAX_LEND_MARKETS));
    const min = Number(v('LEND_MIN_SUPPLY_USD'));
    return { program, referrer, markets, blocked, discover, limit, min: Number.isFinite(min) && min >= 0 ? min : 20_000_000 };
  }

  async function fetchJson(url) {
    try {
      const res = await fetchImpl(url, { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(TIMEOUT_MS) });
      return res.ok ? await res.json() : null;
    } catch {
      return null;
    }
  }

  async function onChainMarkets(net, program, keys) {
    const r = await upstream(net, 'getMultipleAccounts', [keys, { encoding: 'base64', commitment: 'confirmed' }]);
    if (!Array.isArray(r?.value) || r.value.length !== keys.length) return null;
    return new Map(keys.map((k, i) => [k, lendMarket(r.value[i], program)]));
  }

  async function sizes(cfg, list) {
    const out = new Map();
    for (let i = 0; i < list.length; i += LEND_FANOUT) {
      await Promise.all(list.slice(i, i + LEND_FANOUT).map(async (m) => {
        const s = supplyUsd(await fetchJson(cfg.discover.metrics.replace('{market}', m.address)));
        if (s !== null) out.set(m.address, s);
      }));
    }
    return out;
  }

  async function marketSet(net, cfg) {
    const key = `${net}:${cfg.program}:set:${cfg.markets.join(',')}`;
    const hit = lendCache.get(key);
    if (hit && now() - hit.at < hit.ttl) return hit.value;
    const good = lendCache.get(`${key}:good`)?.value ?? null;
    const keep = (value, ttl) => {
      lendCache.set(key, { at: now(), ttl, value });
      if (ttl === LEND_LIST_TTL_MS || !cfg.discover) lendCache.set(`${key}:good`, { value });
      return value;
    };
    const label = (list) => list.map((m, i) => ({ address: m.address, name: marketLabel(m.name, i === 0 && m.address === cfg.markets[0]) }));
    const [anchor] = cfg.markets;
    const base = await onChainMarkets(net, cfg.program, cfg.markets);
    const owner = base?.get(anchor)?.owner;
    if (!owner) return good;
    if (cfg.discover) {
      const list = kaminoList(await fetchJson(cfg.discover.list), owner)?.slice(0, LEND_CANDIDATES);
      if (list?.length) {
        const keys = pickMarkets(list, await sizes(cfg, list), { anchor, min: cfg.min });
        const chain = keys.length > 1 ? await onChainMarkets(net, cfg.program, keys) : base;
        const picked = chain ? keys.filter((k) => chain.get(k)?.owner === owner).slice(0, cfg.limit).map((k) => ({ address: k, name: chain.get(k).name })) : [];
        if (picked[0]?.address === anchor) return keep(label(picked), LEND_LIST_TTL_MS);
      }
      if (good) return keep(good, LEND_TTL_MS);
    }
    return keep(label(cfg.markets.filter((k) => base.get(k)?.owner === owner).map((k) => ({ address: k, name: base.get(k).name }))), LEND_TTL_MS);
  }

  async function reservesOf(net, program, market) {
    const key = `${net}:${program}:${market}`;
    const hit = lendCache.get(key);
    if (hit && now() - hit.at < LEND_TTL_MS) return hit.value;
    const r = await upstream(net, 'getProgramAccounts', [
      program,
      { encoding: 'base64', commitment: 'confirmed', dataSlice: { offset: 0, length: 0 }, filters: [{ dataSize: RESERVE_SIZE }, { memcmp: { offset: 32, bytes: market } }] },
    ]);
    if (!Array.isArray(r)) return lendCache.get(key)?.value ?? null;
    const list = [...new Set(r.map((e) => e?.pubkey).filter((k) => typeof k === 'string' && base58Length(k) === 32))].sort().slice(0, MAX_RESERVES);
    lendCache.set(key, { at: now(), value: list });
    return list;
  }

  async function lend(net, country) {
    const cfg = lendConfig(net);
    if (!cfg || !upstreamUrl(net)) return json({ error: 'unavailable' }, 503);
    const set = await marketSet(net, cfg);
    if (!set) return json({ error: 'upstream' }, 502);
    const markets = [];
    for (const m of set) {
      const reserves = await reservesOf(net, cfg.program, m.address);
      if (!reserves) {
        if (!markets.length && m === set[0]) return json({ error: 'upstream' }, 502);
        continue;
      }
      if (reserves.length) markets.push({ ...m, reserves });
    }
    if (!markets.length) return json({ error: 'unavailable' }, 503);
    const blocked = !country || cfg.blocked.has(country.toUpperCase());
    return json({ network: net, program: cfg.program, referrer: cfg.referrer, markets, blocked });
  }

  const books = new Map();

  async function book(url, net) {
    const base = String(env?.[`DLOB_URL_${net.toUpperCase()}`] ?? '').trim();
    const market = url.searchParams.get('market') ?? '';
    if (!/^[A-Z0-9]{1,12}-PERP$/.test(market)) return json({ error: 'bad market' }, 400);
    if (!/^https:\/\//.test(base)) return json({ error: 'unavailable' }, 503);
    const key = `${net}:${market}`;
    const hit = books.get(key);
    if (hit && now() - hit.at < BOOK_TTL_MS) return json(hit.value, 200, { 'cache-control': 'public, max-age=1' });
    let data;
    try {
      const res = await fetchImpl(`${base}/l2?marketName=${market}&depth=${BOOK_DEPTH}&includeVamm=true&includeOracle=true`, { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(TIMEOUT_MS) });
      data = res.ok ? await res.json() : null;
    } catch {
      data = null;
    }
    const side = (rows) => (Array.isArray(rows) ? rows : [])
      .map((r) => ({ price: String(r?.price ?? ''), size: String(r?.size ?? ''), sources: Object.keys(r?.sources ?? {}).filter((k) => /^[a-z]{1,16}$/.test(k)) }))
      .filter((r) => /^\d{1,20}$/.test(r.price) && /^\d{1,24}$/.test(r.size))
      .slice(0, BOOK_DEPTH);
    if (!data || !Array.isArray(data.bids) || !Array.isArray(data.asks)) return json({ error: 'upstream' }, 502);
    const value = { network: net, market, bids: side(data.bids), asks: side(data.asks), oracle: /^\d{1,20}$/.test(String(data.oracle ?? '')) ? String(data.oracle) : null, slot: Number.isInteger(data.slot) ? data.slot : null, ts: Number.isInteger(data.ts) ? data.ts : null };
    if (books.size > 64) books.clear();
    books.set(key, { at: now(), value });
    return json(value, 200, { 'cache-control': 'public, max-age=1' });
  }

  function perpConfig(net, country) {
    const v = (name) => String(env?.[`${name}_${net.toUpperCase()}`] ?? env?.[name] ?? '').trim();
    const program = v('PERP_PROGRAM');
    const builder = v('BUILDER_WALLET') || v('FEE_WALLET');
    const fee = v('BUILDER_FEE_TENTH_BPS');
    if (base58Length(program) !== 32 || base58Length(builder) !== 32 || !/^\d{1,4}$/.test(fee) || Number(fee) > 1000) return null;
    const blocked = new Set((v('PERP_BLOCKED_COUNTRIES') || 'US').split(',').map((c) => c.trim().toUpperCase()).filter(Boolean));
    return { network: net, program, builder, builder_fee_tenth_bps: Number(fee), blocked: !country || blocked.has(country.toUpperCase()) };
  }

  async function handle(request) {
    const res = await route(request);
    const origin = request.headers.get('origin') ?? '';
    if (!LOCAL_ORIGIN.test(origin)) return res;
    const out = new Response(res.body, res);
    out.headers.set('access-control-allow-origin', origin);
    out.headers.set('access-control-allow-methods', 'GET, POST, OPTIONS');
    out.headers.set('access-control-allow-headers', 'content-type');
    out.headers.set('vary', 'origin');
    return out;
  }

  async function route(request) {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204 });
    const { pathname } = new URL(request.url);
    try {
      if (pathname === '/health') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        return json({ status: 'ok', version: pkg.version, networks: Object.keys(NETWORKS).filter(upstreamUrl) });
      }
      if (pathname === '/v1/config') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const want = new URL(request.url).searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        const config = predictConfig(want);
        if (!config) return json({ error: 'unavailable' }, 503);
        const w = want === 'mainnet' ? world.config(request.cf?.country ?? request.headers.get('cf-ipcountry')) : null;
        return json(w ? { ...config, world: w } : config, 200, { 'cache-control': w ? 'private, max-age=300' : 'public, max-age=300' });
      }
      if (pathname === '/v1/lend') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown', 2);
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const want = new URL(request.url).searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        return await lend(want, request.cf?.country ?? request.headers.get('cf-ipcountry'));
      }
      if (pathname === '/v1/perp/book') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const url = new URL(request.url);
        const want = url.searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        return await book(url, want);
      }
      if (pathname === '/v1/perp/config') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const want = new URL(request.url).searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        const config = perpConfig(want, request.cf?.country ?? request.headers.get('cf-ipcountry'));
        if (!config) return json({ error: 'unavailable' }, 503);
        return json(config, 200, { 'cache-control': 'private, max-age=300' });
      }
      if (pathname === '/v1/markets') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const url = new URL(request.url);
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown', url.searchParams.has('wallet') ? 3 : 2);
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const want = url.searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        return await markets(url, want);
      }
      if (pathname.startsWith('/v1/world/')) return await world.handle(request, pathname.slice('/v1/world'.length), request.cf?.country ?? request.headers.get('cf-ipcountry'));
      const net = pathname.slice(1);
      if (!Object.hasOwn(NETWORKS, net)) return json({ error: 'not found' }, 404);
      if (request.method !== 'POST') return json({ error: 'method not allowed' }, 405, { allow: 'POST, OPTIONS' });
      return await rpc(request, net);
    } catch (e) {
      console.warn(`handler ${pathname.slice(0, 16)} ${e?.name ?? 'error'}`);
      return json({ error: 'unavailable' }, 503);
    }
  }

  return { handle };
}
