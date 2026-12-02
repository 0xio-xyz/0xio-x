export const OI_FULL_PCT = 10;
export const FUNDING_FULL_PCT = 0.03;
export const LEVERAGE_LED = 50;
export const SNAPSHOT_EVERY_MS = 60 * 60 * 1000;
export const SNAPSHOT_KEEP_MS = 26 * 3600 * 1000;
const LABELS = { leverage_long: 'Crowded long', leverage_short: 'Crowded short', spot: 'Spot-led' };

export function score({ oiChange24hPct, funding8hPct }) {
  const oi = Math.min(1, Math.max(0, oiChange24hPct ?? 0) / OI_FULL_PCT);
  const f = Math.min(1, Math.abs(funding8hPct ?? 0) / FUNDING_FULL_PCT);
  return Math.round(50 * oi + 50 * f);
}

export function classify({ oiChange24hPct, funding8hPct, priceChange24hPct }) {
  const s = score({ oiChange24hPct, funding8hPct });
  const read = s < LEVERAGE_LED ? 'spot' : (priceChange24hPct ?? 0) >= 0 ? 'leverage_long' : 'leverage_short';
  return { score: s, read, label: LABELS[read] };
}

export function addSnapshot(series, t, oi) {
  const s = (Array.isArray(series) ? series : []).filter((p) => Array.isArray(p) && Number.isFinite(p[0]) && Number.isFinite(p[1]) && t - p[0] <= SNAPSHOT_KEEP_MS);
  if (s.length && t - s[s.length - 1][0] < SNAPSHOT_EVERY_MS) return { series: s, changed: false };
  return { series: [...s, [t, oi]], changed: true };
}

export function changeFrom(series, t, oi, hours = 24, slackMs = 90 * 60 * 1000) {
  const target = t - hours * 3600 * 1000;
  let best = null;
  for (const p of series ?? []) if (Math.abs(p[0] - target) <= slackMs && (!best || Math.abs(p[0] - target) < Math.abs(best[0] - target))) best = p;
  return best && best[1] > 0 ? ((oi - best[1]) / best[1]) * 100 : null;
}
