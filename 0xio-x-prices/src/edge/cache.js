const ORIGIN = 'https://cache.0xio-x-prices.internal/';

export const LAST_GOOD_EVERY_MS = 4 * 3600 * 1000;

// Free plan KV allows 1,000 writes a day: a last good value is written only when it changed and its stored copy is older than lastGoodEveryMs, checked against KV so new isolates do not rewrite it.
export function makeStore({ cache, kv, now, lastGoodEveryMs = LAST_GOOD_EVERY_MS }) {
  const mem = new Map();
  const inflight = new Map();
  const savedAt = new Map();

  async function fromCache(key, ttlMs) {
    if (!cache) return null;
    try {
      const res = await cache.match(new Request(ORIGIN + key));
      if (!res) return null;
      const e = await res.json();
      return Number.isFinite(e?.at) && now() - e.at < ttlMs ? e : null;
    } catch {
      return null;
    }
  }

  async function save(key, e, ttlMs) {
    mem.set(key, e);
    if (cache) {
      try {
        await cache.put(new Request(ORIGIN + key), new Response(JSON.stringify(e), { headers: { 'content-type': 'application/json', 'cache-control': `max-age=${Math.ceil(ttlMs / 1000)}` } }));
      } catch {}
    }
    if (!kv) return;
    const body = JSON.stringify(e.value);
    let w = savedAt.get(key);
    if (!w) {
      try {
        const raw = await kv.get(key);
        const old = raw ? JSON.parse(raw) : null;
        w = Number.isFinite(old?.at) ? { at: old.at, body: JSON.stringify(old.value) } : { at: 0, body: null };
      } catch {
        w = { at: 0, body: null };
      }
      savedAt.set(key, w);
    }
    if (w.body === body || now() - w.at < lastGoodEveryMs) return;
    savedAt.set(key, { at: now(), body });
    try {
      await kv.put(key, JSON.stringify(e));
    } catch {}
  }

  async function lastGood(key) {
    const m = mem.get(key);
    if (m) return m;
    if (!kv) return null;
    try {
      const raw = await kv.get(key);
      const e = raw ? JSON.parse(raw) : null;
      if (Number.isFinite(e?.at) && e.value !== undefined) {
        mem.set(key, e);
        return e;
      }
    } catch {}
    return null;
  }

  async function get(key, ttlMs, load) {
    const m = mem.get(key);
    if (m && now() - m.at < ttlMs) return { ...m, stale: false };
    const c = await fromCache(key, ttlMs);
    if (c) {
      mem.set(key, c);
      return { ...c, stale: false };
    }
    if (inflight.has(key)) return inflight.get(key);
    const p = (async () => {
      try {
        const { value, tier } = await load();
        const e = { value, at: now(), tier };
        await save(key, e, ttlMs);
        return { ...e, stale: false };
      } catch (err) {
        const lg = await lastGood(key);
        if (lg) return { ...lg, tier: 'cache', stale: true };
        throw err;
      } finally {
        inflight.delete(key);
      }
    })();
    inflight.set(key, p);
    return p;
  }

  async function ages(keys) {
    const out = {};
    for (const k of keys) {
      const e = mem.get(k) ?? (await lastGood(k));
      out[k] = e ? Math.round((now() - e.at) / 1000) : null;
    }
    return out;
  }

  return { get, ages };
}
