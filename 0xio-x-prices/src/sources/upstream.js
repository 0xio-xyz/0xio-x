export const PRO = 'https://pro-api.coingecko.com/api/v3';
export const FREE = 'https://api.coingecko.com/api/v3';
const REJECT_PAUSE_MS = 10 * 60 * 1000;

export class UpstreamError extends Error {
  constructor(status) {
    super('upstream unavailable');
    this.status = status;
  }
}

export function keyExpiry(env) {
  const d = /^\d{4}-\d{2}-\d{2}$/.test(env?.CG_PRO_KEY_EXPIRES ?? '') ? Date.parse(env.CG_PRO_KEY_EXPIRES + 'T23:59:59Z') : NaN;
  return Number.isFinite(d) ? d : null;
}

export function proState(env, state, now) {
  const configured = typeof env?.CG_PRO_API_KEY === 'string' && env.CG_PRO_API_KEY.length > 0;
  const exp = keyExpiry(env);
  const expired = exp !== null && now > exp;
  const rejected = state.proRejectedAt !== null && now - state.proRejectedAt < REJECT_PAUSE_MS;
  return { configured, expires: exp === null ? null : new Date(exp).toISOString(), expired, rejected, usable: configured && !expired && !rejected };
}

export function makeUpstream({ env, fetchImpl, now, timeoutMs = 8000 }) {
  const state = { proRejectedAt: null, last: null };

  async function get(path, only = null) {
    const tiers = (proState(env, state, now()).usable ? ['pro', 'free'] : ['free']).filter((t) => !only || t === only);
    let status = 0;
    for (const tier of tiers) {
      const headers = { accept: 'application/json', 'user-agent': '0xio-x-prices/1' };
      if (tier === 'pro') headers['x-cg-pro-api-key'] = env.CG_PRO_API_KEY;
      else if (env?.CG_DEMO_API_KEY) headers['x-cg-demo-api-key'] = env.CG_DEMO_API_KEY;
      try {
        const res = await fetchImpl((tier === 'pro' ? PRO : FREE) + path, { headers, signal: AbortSignal.timeout(timeoutMs) });
        status = res.status;
        if (res.ok) {
          const data = await res.json();
          state.last = tier;
          return { data, tier };
        }
        console.warn(`upstream ${tier} ${res.status} ${path.split('?')[0]}`);
        if (tier === 'pro' && (res.status === 401 || res.status === 403)) state.proRejectedAt = now();
      } catch (e) {
        console.warn(`upstream ${tier} ${e?.name ?? 'error'} ${path.split('?')[0]}`);
      }
    }
    throw new UpstreamError(status);
  }

  return { get, state };
}
