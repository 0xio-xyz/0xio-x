export function makeLimiter({ binding, perMinute, now }) {
  const windows = new Map();

  function local(ip, cost) {
    const t = now();
    const w = windows.get(ip);
    if (!w || t - w.start >= 60_000) {
      if (windows.size > 10_000) windows.clear();
      windows.set(ip, { start: t, count: cost });
      return cost <= perMinute ? { ok: true } : { ok: false, retryAfter: 60 };
    }
    w.count += cost;
    if (w.count <= perMinute) return { ok: true };
    return { ok: false, retryAfter: Math.max(1, Math.ceil((w.start + 60_000 - t) / 1000)) };
  }

  async function check(ip, cost = 1) {
    const l = local(ip, cost);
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
