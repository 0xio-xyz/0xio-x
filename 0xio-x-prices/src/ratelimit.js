export function makeLimiter({ binding, perMinute, now }) {
  const windows = new Map();

  function local(ip) {
    const t = now();
    const w = windows.get(ip);
    if (!w || t - w.start >= 60_000) {
      if (windows.size > 10_000) windows.clear();
      windows.set(ip, { start: t, count: 1 });
      return { ok: true };
    }
    w.count += 1;
    if (w.count <= perMinute) return { ok: true };
    return { ok: false, retryAfter: Math.max(1, Math.ceil((w.start + 60_000 - t) / 1000)) };
  }

  async function check(ip) {
    const l = local(ip);
    if (!l.ok || !binding) return l;
    try {
      const { success } = await binding.limit({ key: ip });
      return success ? l : { ok: false, retryAfter: 60 };
    } catch (e) {
      console.warn(`rate limit binding ${e?.name ?? 'error'}`);
      return l;
    }
  }

  return { check };
}
