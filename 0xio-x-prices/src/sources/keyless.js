import { UpstreamError } from './upstream.js';

export const JUPITER = 'https://api.jup.ag';
export const GECKOTERMINAL = 'https://api.geckoterminal.com/api/v2';
const BACKOFF_BASE_MS = 30 * 1000;
const BACKOFF_MAX_MS = 10 * 60 * 1000;

export const perMinute = (v, fallback) => (Number.isInteger(Number(v)) && Number(v) > 0 && Number(v) <= 600 ? Number(v) : fallback);

// Calls stay inside each source's published per IP limit: a sliding budget per isolate, a pause when the source reports no calls left, and a 429 pauses it (Retry-After or doubling backoff) instead of retrying.
export function makeKeyless({ name, base, fetchImpl, now, perMinute: rate, windowMs = 60 * 1000, headers = {}, timeoutMs = 8000 }) {
  const limit = Math.max(1, Math.round((rate * windowMs) / 60000));
  const sent = [];
  const state = { lastStatus: null, rateLimitedAt: null, pausedUntil: 0, streak: 0, budgetSkips: 0 };

  function free() {
    const t = now();
    while (sent.length && t - sent[0] >= windowMs) sent.shift();
    return t < state.pausedUntil ? 0 : limit - sent.length;
  }

  function take() {
    if (free() <= 0) return false;
    sent.push(now());
    return true;
  }

  async function get(path) {
    if (!take()) {
      state.budgetSkips += 1;
      throw new UpstreamError(429);
    }
    let status = 0;
    try {
      const res = await fetchImpl(base + path, { headers: { accept: 'application/json', 'user-agent': '0xio-x-prices/1', ...headers }, signal: AbortSignal.timeout(timeoutMs) });
      status = res.status;
      state.lastStatus = status;
      const reset = Number(res.headers.get('x-ratelimit-reset')) * 1000;
      if (res.headers.get('x-ratelimit-remaining') === '0' && reset > now() && reset - now() <= 60 * 1000) state.pausedUntil = Math.max(state.pausedUntil, reset);
      if (res.ok) {
        state.streak = 0;
        return await res.json();
      }
      console.warn(`upstream ${name} ${status} ${path.split('?')[0]}`);
      if (status === 429) {
        const after = Number(res.headers.get('retry-after'));
        state.rateLimitedAt = now();
        state.pausedUntil = now() + (after > 0 && after <= 3600 ? after * 1000 : Math.min(BACKOFF_MAX_MS, BACKOFF_BASE_MS * 2 ** state.streak));
        state.streak += 1;
      }
    } catch (e) {
      console.warn(`upstream ${name} ${e?.name ?? 'error'} ${path.split('?')[0]}`);
    }
    throw new UpstreamError(status);
  }

  function health() {
    return {
      limit_per_minute: rate,
      window_s: windowMs / 1000,
      last_status: state.lastStatus,
      rate_limited_at: state.rateLimitedAt === null ? null : new Date(state.rateLimitedAt).toISOString(),
      rate_limited_streak: state.streak,
      paused_until: state.pausedUntil > now() ? new Date(state.pausedUntil).toISOString() : null,
      budget_skips: state.budgetSkips,
    };
  }

  return { get, free, health, state };
}
