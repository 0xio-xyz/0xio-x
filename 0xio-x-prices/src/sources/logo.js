const TYPES = new Set(['image/png', 'image/webp', 'image/jpeg']);
const HOSTS = [
  ['storage.googleapis.com', '/tokens-asset-logos-prd/'],
  ['api.tokens.xyz', '/logos/'],
];
export const MAX_BYTES = 256 * 1024;
const MEMORY_ITEMS = 64;
const MISS_MS = 10 * 60 * 1000;
const KV_TTL_S = 7 * 86400;

export function allowedLogoURL(u) {
  try {
    const url = new URL(u);
    return url.protocol === 'https:' && !url.username && !url.port && HOSTS.some(([h, p]) => url.hostname === h && url.pathname.startsWith(p)) ? url.toString() : null;
  } catch {
    return null;
  }
}

export function makeLogos({ fetchImpl, kv, now, timeoutMs = 8000 }) {
  const mem = new Map();
  const misses = new Map();
  const inflight = new Map();

  function remember(key, e) {
    mem.delete(key);
    mem.set(key, e);
    if (mem.size > MEMORY_ITEMS) mem.delete(mem.keys().next().value);
  }

  async function download(src) {
    const url = allowedLogoURL(src);
    if (!url) return null;
    try {
      const res = await fetchImpl(url, { headers: { accept: 'image/webp,image/png,image/jpeg' }, signal: AbortSignal.timeout(timeoutMs) });
      const type = (res.headers.get('content-type') ?? '').split(';')[0].trim().toLowerCase();
      if (!res.ok || !TYPES.has(type) || Number(res.headers.get('content-length') ?? 0) > MAX_BYTES) return null;
      const bytes = await res.arrayBuffer();
      return bytes.byteLength > 0 && bytes.byteLength <= MAX_BYTES ? { bytes, type } : null;
    } catch {
      return null;
    }
  }

  async function get(key, source) {
    const m = mem.get(key);
    if (m) return m;
    const miss = misses.get(key);
    if (miss && now() - miss < MISS_MS) return null;
    if (inflight.has(key)) return inflight.get(key);
    const p = (async () => {
      try {
        if (kv) {
          try {
            const { value, metadata } = await kv.getWithMetadata(key, { type: 'arrayBuffer' });
            if (value && TYPES.has(metadata?.type) && value.byteLength <= MAX_BYTES) {
              const e = { bytes: value, type: metadata.type };
              remember(key, e);
              return e;
            }
          } catch {}
        }
        const src = await source();
        const e = src ? await download(src) : null;
        if (!e) {
          misses.set(key, now());
          if (misses.size > 1000) misses.clear();
          return null;
        }
        remember(key, e);
        if (kv) {
          try {
            await kv.put(key, e.bytes, { expirationTtl: KV_TTL_S, metadata: { type: e.type } });
          } catch {}
        }
        return e;
      } finally {
        inflight.delete(key);
      }
    })();
    inflight.set(key, p);
    return p;
  }

  return { get };
}
