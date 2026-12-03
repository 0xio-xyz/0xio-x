export const LEVERAGES = [5, 10, 20];
export const SIDES = ['long', 'short'];
export const MAINTENANCE = 0.005;
export const RED_NUMBER = 0.1;
export const RED_ISLAND = 0.25;
export const HORIZON_DAYS = 1;
export const STEP_MS = 4 * 3600 * 1000;
export const FUNDINGS_PER_DAY = 3;

// Abramowitz and Stegun 7.1.26, the same erf the CX-1A board uses (error under 1.5e-7).
function erf(x) {
  const s = Math.sign(x), a = Math.abs(x), t = 1 / (1 + 0.3275911 * a);
  return s * (1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-a * a));
}

export const normCdf = (x) => 0.5 * (1 + erf(x / Math.SQRT2));

export function closesEvery(candles, stepMs = STEP_MS) {
  const last = new Map();
  for (const c of candles) if (Array.isArray(c) && Number.isFinite(c[0]) && Number.isFinite(c[4]) && c[4] > 0) last.set(Math.floor(c[0] / stepMs), c);
  return [...last.entries()].sort((a, b) => a[0] - b[0]).map(([k, c]) => [k, c[4]]);
}

export function dailySigma(buckets, stepMs = STEP_MS) {
  const r = [];
  for (let i = 1; i < buckets.length; i++) if (buckets[i][0] - buckets[i - 1][0] === 1) r.push(Math.log(buckets[i][1] / buckets[i - 1][1]));
  if (r.length < 2) return null;
  const m = r.reduce((a, b) => a + b, 0) / r.length;
  const v = r.reduce((a, b) => a + (b - m) * (b - m), 0) / (r.length - 1);
  const s = Math.sqrt(v * (86400000 / stepMs));
  return Number.isFinite(s) && s > 0 ? { sigma: s, returns: r.length } : null;
}

export function liquidationPrice(entry, leverage, side, mm = MAINTENANCE) {
  return side === 'long' ? entry * (1 - 1 / leverage + mm) : entry * (1 + 1 / leverage - mm);
}

export const level = (p) => (p >= RED_ISLAND ? 'hi' : p >= RED_NUMBER ? 'md' : 'lo');

// Funding paid over the horizon eats margin, so the barrier moves by price x funding per day.
// A long pays positive funding (barrier rises toward price), a short pays negative funding (barrier falls toward price).
export function oddsFor({ price, liq, side, sigma, funding8hPct = 0, days = HORIZON_DAYS }) {
  if (!(price > 0) || !(liq > 0) || !(sigma > 0) || !SIDES.includes(side)) return null;
  const barrier = liq + (price * FUNDINGS_PER_DAY * days * (funding8hPct || 0)) / 100;
  const crossed = side === 'long' ? price <= barrier : price >= barrier;
  const away = crossed ? 0 : Math.abs(Math.log(price / barrier)) / sigma;
  const odds = crossed ? 1 : Math.min(1, 2 * normCdf(-away / Math.sqrt(days)));
  return { odds, level: level(odds), liq, away };
}

export function table({ price, sigma, funding8hPct = 0, leverages = LEVERAGES, mm = MAINTENANCE }) {
  const out = {};
  for (const lev of leverages) {
    out[lev] = {};
    for (const side of SIDES) out[lev][side] = oddsFor({ price, liq: liquidationPrice(price, lev, side, mm), side, sigma, funding8hPct });
  }
  return out;
}

export const fundingPerDayUsd = (notional, funding8hPct, side) => (notional * funding8hPct * FUNDINGS_PER_DAY * (side === 'short' ? -1 : 1)) / 100;
