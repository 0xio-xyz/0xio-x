import { UpstreamError } from './upstream.js';

export const TOKENS = 'https://api.tokens.xyz/v1';
const REJECT_PAUSE_MS = 10 * 60 * 1000;
const RETRY_BASE_MS = 250;
const RETRY_JITTER_MS = 150;

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export function makeTokens({ env, fetchImpl, now, wait = sleep, random = Math.random, maxRetries = 3, timeoutMs = 8000 }) {
  const state = { lastStatus: null, rateLimitedAt: null, rejectedAt: null, last429Streak: 0 };
  const configured = typeof env?.TOKENS_API_KEY === 'string' && env.TOKENS_API_KEY.length > 0;

  const usable = () => configured && !(state.rejectedAt !== null && now() - state.rejectedAt < REJECT_PAUSE_MS);

  async function call(path, body) {
    if (!usable()) throw new UpstreamError(0);
    const init = { method: body ? 'POST' : 'GET', headers: { accept: 'application/json', 'x-api-key': env.TOKENS_API_KEY } };
    if (body) {
      init.headers['content-type'] = 'application/json';
      init.body = JSON.stringify(body);
    }
    for (let attempt = 0; ; attempt += 1) {
      let status = 0;
      try {
        const res = await fetchImpl(TOKENS + path, { ...init, signal: AbortSignal.timeout(timeoutMs) });
        status = res.status;
        state.lastStatus = status;
        if (res.ok) {
          state.last429Streak = 0;
          return await res.json();
        }
        console.warn(`upstream tokens ${status} ${path.split('?')[0]}`);
        if (status === 401 || status === 403) state.rejectedAt = now();
        if (status === 429) {
          state.rateLimitedAt = now();
          state.last429Streak += 1;
        }
      } catch (e) {
        console.warn(`upstream tokens ${e?.name ?? 'error'} ${path.split('?')[0]}`);
      }
      const retryable = status === 0 || status === 429 || status >= 500;
      if (!retryable || attempt >= maxRetries) throw new UpstreamError(status);
      await wait(RETRY_BASE_MS * 2 ** attempt + Math.floor(random() * RETRY_JITTER_MS));
    }
  }

  function health() {
    return {
      configured,
      last_status: state.lastStatus,
      rate_limited_at: state.rateLimitedAt === null ? null : new Date(state.rateLimitedAt).toISOString(),
      rate_limited_streak: state.last429Streak,
      paused_after_rejection: configured && !usable(),
    };
  }

  return { get: (path) => call(path), post: (path, body) => call(path, body), usable, health, state };
}

export async function pool(items, limit, fn) {
  const out = new Array(items.length);
  let i = 0;
  const workers = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (i < items.length) {
      const k = i++;
      out[k] = await fn(items[k], k);
    }
  });
  await Promise.all(workers);
  return out;
}
