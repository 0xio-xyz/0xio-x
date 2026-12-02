import { LEVERAGES, SIDES, fundingPerDayUsd, level as rawLevel, oddsFor } from './odds.js';

export const ASSETS = ['BTC', 'ETH', 'SOL'];
export const HYSTERESIS = 0.01;
export const ODDS_MOVE = 0.005;
export const PRICE_MOVE = 0.002;
export const SCORE_MOVE = 5;
export const FLOW_MOVE = 0.1;
export const HEARTBEAT_S = 10 * 60;
export const ROUTINE_GAP_S = 60;
export const FLOW_GAP_S = 5 * 60;
export const STALE_S = 20 * 60;
export const START_COOLDOWN_S = 6 * 3600;
export const ALERT_COOLDOWN_S = 30 * 60;
const RANK = { lo: 0, md: 1, hi: 2 };

export const oddsChannel = (asset, lev) => `odds:${asset}:${lev}`;
export const crowdingChannel = (asset) => `crowding:${asset}`;
export const FLOW_CHANNEL = 'flow:solana';
export const CHANNELS = [...ASSETS.flatMap((a) => LEVERAGES.map((l) => oddsChannel(a, l))), ...ASSETS.map(crowdingChannel), FLOW_CHANNEL];

// A level only drops once the odds are a point under its threshold, so a value sitting on 10 or 25 percent does not flap.
export function stickyLevel(odds, prev) {
  const raw = rawLevel(odds);
  if (!prev || RANK[raw] >= RANK[prev]) return raw;
  const held = rawLevel(odds + HYSTERESIS);
  return RANK[held] < RANK[prev] ? held : prev;
}

const pct = (p) => (Math.round(p * 1000) / 10).toFixed(1) + '%';
const r4 = (x) => Math.round(x * 1e4) / 1e4;
const usd = (x) => {
  const a = Math.abs(x), s = x < 0 ? '-$' : '$';
  return a >= 1e6 ? s + (a / 1e6).toFixed(1) + 'M' : a >= 1e3 ? s + (a / 1e3).toFixed(0) + 'K' : s + a.toFixed(0);
};

export function marketState(a, lev, prev, t) {
  const s = {};
  for (const side of SIDES) {
    const o = a.odds?.[lev]?.[side];
    if (!o) return null;
    s[side] = { odds: o.odds, level: stickyLevel(o.odds, prev?.[side]?.level), liq: o.liq, away: o.away };
  }
  return { price: a.price, sigma: a.sigma_daily, funding8h: a.funding_8h_pct ?? 0, long: s.long, short: s.short, asOf: t };
}

export function positionState(row, a, prev, t) {
  const o = oddsFor({ price: a.price, liq: row.liq, side: row.side, sigma: a.sigma_daily, funding8hPct: a.funding_8h_pct ?? 0 });
  if (!o) return null;
  const distance = row.side === 'long' ? (a.price - row.liq) / a.price : (row.liq - a.price) / a.price;
  return {
    title: row.title, mark: a.price, liquidation: row.liq, entry: row.entry, distance: r4(distance),
    odds: r4(o.odds), level: stickyLevel(o.odds, prev?.level), away: Math.round(o.away * 1000) / 1000,
    fundingDay: Math.round(fundingPerDayUsd(row.notional, a.funding_8h_pct ?? 0, row.side) * 100) / 100,
    asOf: t,
  };
}

export function crowdingState(c, t) {
  return { score: c.score, read: c.read, label: c.label, oiChange24h: c.oi_change_24h_pct, funding8h: c.funding_8h_pct, priceChange24h: c.price_change_24h_pct, asOf: t };
}

export function flowState(f, t) {
  const lead = f.spikes?.[0] ?? f.inflows?.[0] ?? f.outflows?.[0];
  if (!lead) return null;
  const direction = lead.spike ?? (lead.net_usd.h1 >= 0 ? 'in' : 'out');
  return { symbol: lead.symbol, mint: lead.mint, kind: lead.kind, direction, spike: !!lead.spike, netM15: lead.net_usd.m15, netH1: lead.net_usd.h1, buyH1: lead.buy_usd.h1, sellH1: lead.sell_usd.h1, totalNetH1: f.net_h1_usd, asOf: t };
}

const levelsOf = (s) => (s.long ? { long: s.long.level, short: s.short.level } : { self: s.level });
const oddsOf = (s) => (s.long ? [s.long.odds, s.short.odds] : [s.odds]);

export function decideOdds(prev, next, sentAt, t) {
  if (!prev) return { priority: 5, alert: null };
  const a = levelsOf(prev), b = levelsOf(next);
  const up = Object.keys(b).filter((k) => RANK[b[k]] > RANK[a[k] ?? 'lo']);
  if (up.length) return { priority: 10, alert: up.find((k) => b[k] === 'hi') ?? null, up };
  if (Object.keys(b).some((k) => b[k] !== a[k])) return { priority: 5, alert: null };
  if (t - sentAt < ROUTINE_GAP_S) return null;
  const po = oddsOf(prev), no = oddsOf(next);
  const moved = no.some((x, i) => Math.abs(x - po[i]) >= ODDS_MOVE);
  const pm = prev.price ?? prev.mark, nm = next.price ?? next.mark;
  const priceMoved = pm > 0 && Math.abs(nm - pm) / pm >= PRICE_MOVE;
  if (moved || priceMoved || t - sentAt >= HEARTBEAT_S) return { priority: 5, alert: null };
  return null;
}

export function decideCrowding(prev, next, sentAt, alertAt, t) {
  if (!prev) return { priority: 5, alert: false };
  if (next.read !== 'spot' && prev.read !== next.read) return { priority: 10, alert: t - alertAt >= ALERT_COOLDOWN_S };
  if (prev.read !== next.read) return { priority: 5, alert: false };
  if (t - sentAt < ROUTINE_GAP_S) return null;
  if (Math.abs(next.score - prev.score) >= SCORE_MOVE || t - sentAt >= HEARTBEAT_S) return { priority: 5, alert: false };
  return null;
}

export function decideFlow(prev, next, sentAt, alertAt, t) {
  if (!prev) return { priority: 5, alert: false };
  const newSpike = next.spike && (!prev.spike || prev.mint !== next.mint || prev.direction !== next.direction);
  if (newSpike && t - alertAt >= ALERT_COOLDOWN_S) return { priority: 10, alert: true };
  if (t - sentAt < FLOW_GAP_S) return null;
  const changed = prev.mint !== next.mint || prev.direction !== next.direction || Math.abs(next.netH1 - prev.netH1) >= FLOW_MOVE * Math.max(1, Math.abs(prev.netH1));
  if (changed || t - sentAt >= HEARTBEAT_S) return { priority: 5, alert: false };
  return null;
}

export const shouldStart = (prevLevel, nextLevel, lastStartAt, t) => nextLevel === 'hi' && prevLevel !== 'hi' && t - lastStartAt >= START_COOLDOWN_S;

export function update(state, t, alert = null) {
  return { aps: { timestamp: t, event: 'update', 'content-state': state, 'stale-date': t + STALE_S, ...(alert ? { alert: { ...alert, sound: 'default' } } : {}) } };
}

export function start(state, t, attributesType, attributes, extra, alert) {
  return { aps: { timestamp: t, event: 'start', 'content-state': state, 'stale-date': t + STALE_S, 'attributes-type': attributesType, attributes, ...extra, alert: { ...alert, sound: 'default' } } };
}

export const oddsAlert = (asset, lev, side, o) => ({ title: `${asset} ${lev}x ${side}`, body: `Liquidation odds ${pct(o)}` });
export const positionAlert = (title, o) => ({ title, body: `Liquidation odds ${pct(o)}` });
export const crowdingAlert = (asset, s) => ({ title: asset, body: s.label });
export const flowAlert = (s) => ({ title: s.symbol, body: `${s.direction === 'in' ? 'Net buys' : 'Net sells'} ${usd(Math.abs(s.netM15))} in 15m` });
