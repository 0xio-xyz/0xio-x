import { makeLimiter } from './ratelimit.js';
import { MARKET_SIZE, b58encode, compact, decodeMarket, fromBase64, page, tokenAmount } from './markets.js';

export const NETWORKS = { mainnet: 'RPC_URL_MAINNET', devnet: 'RPC_URL_DEVNET' };
const MAX_BODY = 64 * 1024;
const MAX_BATCH = 10;
const MAX_TX_BYTES = 1232;
const MAX_KEYS = 100;
const MAX_SIGNATURES = 256;
const GPA_TTL_MS = 15 * 1000;
const GPA_ENTRIES = 500;
const TIMEOUT_MS = 8000;
const TOKEN_PROGRAM = 'TokenkegQfeZyiNwAJbNbGKPFXCWuBjqS5GxivxQ3uZ';
const PAGE = 20;
const MAX_PAGE = 50;
const METHODS = new Set([
  'getAccountInfo',
  'getMultipleAccounts',
  'getProgramAccounts',
  'getTokenAccountsByOwner',
  'getBalance',
  'getLatestBlockhash',
  'simulateTransaction',
  'sendTransaction',
  'getSignatureStatuses',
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

export function createApp({ env, fetchImpl = fetch, now = Date.now }) {
  const limiter = makeLimiter({ binding: env?.IP_LIMIT, perMinute: Number(env?.RATE_LIMIT_PER_MINUTE) || 120, now });
  const sendLimiter = makeLimiter({ binding: null, perMinute: Number(env?.SEND_PER_MINUTE) || 10, now });
  const programs = new Set(String(env?.GPA_PROGRAMS ?? '').split(',').map((s) => s.trim()).filter(Boolean));
  const gpa = new Map();

  const upstreamUrl = (net) => (typeof env?.[NETWORKS[net]] === 'string' && env[NETWORKS[net]].length > 0 ? env[NETWORKS[net]] : null);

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
    if (method === 'getProgramAccounts' && !programs.has(params[0])) return { error: rpcError(id, -32602, 'program not allowed') };
    if (method === 'sendTransaction' || method === 'simulateTransaction') {
      const problem = txProblem(params);
      if (problem) return { error: rpcError(id, -32602, problem) };
    }
    return { id, method, params };
  }

  async function forward(net, items) {
    const body = items.map((it, i) => ({ jsonrpc: '2.0', id: i, method: it.method, params: it.params }));
    const label = [...new Set(items.map((it) => it.method))].join(',');
    let res;
    let data;
    try {
      res = await fetchImpl(upstreamUrl(net), {
        method: 'POST',
        headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify(body.length === 1 ? body[0] : body),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch (e) {
      console.warn(`upstream ${net} ${e?.name ?? 'error'} ${items.length} ${label}`);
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
      const answers = await forward(net, pending.map((i) => checked[i]));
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
      const res = await fetchImpl(upstreamUrl(net), {
        method: 'POST',
        headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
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
    if (cursor !== null && !/^\d{1,12}\.[1-9A-HJ-NP-Za-km-z]{32,44}$/.test(cursor)) return json({ error: 'bad cursor' }, 400);
    if (wallet !== null && base58Length(wallet) !== 32) return json({ error: 'bad wallet' }, 400);
    const limit = Math.min(MAX_PAGE, Math.max(1, Number.parseInt(q.get('limit') ?? '', 10) || PAGE));
    const all = await allMarkets(net, program);
    if (!all) return json({ error: 'upstream' }, 502);
    const t = Math.floor(now() / 1000);
    const open = all.filter((m) => !m.resolved && m.l_zero > 0 && m.end_ts > t).sort((a, b) => a.end_ts - b.end_ts || (a.address < b.address ? -1 : a.address > b.address ? 1 : 0));
    const { items, next } = page(open, cursor, limit);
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
    if (shown.length) {
      const r = await upstream(net, 'getMultipleAccounts', [shown.map((m) => m.vault), { encoding: 'base64', commitment: 'confirmed' }]);
      (r?.value ?? []).forEach((a, i) => {
        const b = a?.data?.[0];
        if (typeof b === 'string') pools.set(shown[i].address, tokenAmount(fromBase64(b)));
      });
    }
    const out = (m) => compact(m, pools.get(m.address) ?? 0n);
    return json({ network: net, markets: items.map(out), held: held && held.map(out), next }, 200, { 'cache-control': 'private, max-age=15' });
  }

  async function handle(request) {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204 });
    const { pathname } = new URL(request.url);
    try {
      if (pathname === '/health') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        return json({ status: 'ok', networks: Object.keys(NETWORKS).filter(upstreamUrl) });
      }
      if (pathname === '/v1/config') {
        if (request.method !== 'GET' && request.method !== 'HEAD') return json({ error: 'method not allowed' }, 405, { allow: 'GET, OPTIONS' });
        const gate = await limiter.check(request.headers.get('cf-connecting-ip') ?? 'unknown');
        if (!gate.ok) return json({ error: 'rate limited' }, 429, { 'retry-after': String(gate.retryAfter) });
        const want = new URL(request.url).searchParams.get('network') ?? '';
        if (!Object.hasOwn(NETWORKS, want)) return json({ error: 'unknown network' }, 400);
        const config = predictConfig(want);
        if (!config) return json({ error: 'unavailable' }, 503);
        return json(config, 200, { 'cache-control': 'public, max-age=300' });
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
