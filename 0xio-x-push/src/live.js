// Lend health, perp liquidation distance, Jupiter keeper results and Predict resolution, with the user's own levels.
// Same maths and copy as XKit (Live/LiveLevels.swift, Live/LiveWatch.swift, Signals/Alerts.swift); keep them in step.

export const BOUNDS = {
  health_warn: [1.05, 3, 0.05], health_critical: [1.05, 3, 0.05], rate_move: [0.001, 0.05, 0.001],
  dist_first: [0.01, 0.2, 0.005], dist_second: [0.01, 0.2, 0.005], lead_hours: [1, 72, 1], redeem_days: [1, 30, 1],
};
export const DEFAULTS = { lend: true, rate: true, perp: true, predict: true, health_warn: 1.5, health_critical: 1.15, rate_move: 0.005, dist_first: 0.05, dist_second: 0.025, lead_hours: 24, redeem_days: 7 };
export const WARN_GAP_S = 6 * 3600;
export const CRITICAL_GAP_S = 2 * 3600;
export const DIST_GAP_S = 30 * 60;
export const REARM_HEALTH = 0.05;
export const REARM_DIST = 0.005;
export const STUCK_REPEAT_S = 30 * 86400;
export const KEEPER_MIN_AGE_S = 45;
export const KEEPER_MAX_AGE_S = 15 * 60;

const snap = (v, [lo, hi, step]) => {
  const c = Math.min(hi, Math.max(lo, v));
  return Math.round((lo + Math.round((c - lo) / step) * step) * 1e6) / 1e6;
};

export function levels(raw) {
  const o = { ...DEFAULTS };
  if (raw && typeof raw === 'object') {
    for (const k of ['lend', 'rate', 'perp', 'predict']) if (typeof raw[k] === 'boolean') o[k] = raw[k];
    for (const k of Object.keys(BOUNDS)) if (typeof raw[k] === 'number' && Number.isFinite(raw[k])) o[k] = raw[k];
  }
  for (const k of Object.keys(BOUNDS)) o[k] = snap(o[k], BOUNDS[k]);
  if (o.health_warn < 1.1) o.health_warn = 1.1;
  if (o.health_critical >= o.health_warn - 1e-9) o.health_critical = snap(o.health_warn - 0.05, BOUNDS.health_critical);
  if (o.dist_first < 0.015) o.dist_first = 0.015;
  if (o.dist_second >= o.dist_first - 1e-9) o.dist_second = snap(o.dist_first - 0.005, BOUNDS.dist_second);
  return o;
}

const group = (v, d) => v.toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
export const fmt = {
  health: (h) => group(h, 2),
  usd: (v, d = 2) => (Math.abs(v) < 0.5 * 10 ** -d ? '$0' : (v < 0 ? '-$' : '$') + group(Math.abs(v), d)),
  price: (p) => fmt.usd(p, p >= 10000 ? 0 : p >= 1 ? 2 : 4),
  pct1: (d) => (Math.max(0, d) * 100).toFixed(1) + '%',
  qty: (q) => group(q, 2).replace(/\.?0+$/, ''),
};

export function health(holdings, prices) {
  let unhealthy = 0, debt = 0;
  for (const h of holdings) {
    const p = h.stable ? 1 : prices?.[h.symbol]?.price;
    if (!(p > 0)) return null;
    if (h.borrowed) debt += h.amount * p * h.weight;
    else unhealthy += h.amount * p * h.weight;
  }
  return debt > 1e-12 ? { health: unhealthy / debt, unhealthy, debt } : null;
}

export function checkHealth(w, h, l, t) {
  const s = { below: !!w?.below, warnAt: w?.warnAt ?? null, criticalAt: w?.criticalAt ?? null };
  if (h == null || !Number.isFinite(h)) return { state: { ...s, below: false }, alert: null };
  if (h < l.health_critical) {
    s.below = true;
    if (s.criticalAt != null && t - s.criticalAt < CRITICAL_GAP_S) return { state: s, alert: null };
    s.criticalAt = t;
    return { state: s, alert: l.lend ? 'critical' : null };
  }
  if (h < l.health_warn) {
    if (s.below) return { state: s, alert: null };
    s.below = true;
    if (s.warnAt != null && t - s.warnAt < WARN_GAP_S) return { state: s, alert: null };
    s.warnAt = t;
    return { state: s, alert: l.lend ? 'dropping' : null };
  }
  if (h >= l.health_warn + REARM_HEALTH) s.below = false;
  return { state: s, alert: null };
}

export function liquidationPrice(holdings, prices, unhealthy, debt) {
  const b = holdings.filter((x) => x.borrowed).map((x) => ({ ...x, value: x.amount * (x.stable ? 1 : prices?.[x.symbol]?.price ?? 0) })).sort((a, c) => c.value - a.value)[0];
  if (!b || b.amount <= 0) return null;
  const f = Math.max(1, b.weight), others = debt - b.value * f;
  if (unhealthy - others <= 0) return null;
  return { symbol: b.symbol, price: (unhealthy - others) / (b.amount * f), mover: b.symbol };
}

export function lendWarnCopy(h, l, mover, changePct) {
  const pct = changePct == null ? '0' : group(Math.abs(changePct), 0);
  const cause = mover && changePct && pct !== '0' ? `${mover} ${changePct > 0 ? 'rose' : 'fell'} ${pct}% today. ` : '';
  return { title: 'Lend health ' + fmt.health(h), body: cause + 'Repay a little to stay above ' + fmt.health(l.health_warn) + '.' };
}

export function lendCriticalCopy(h, liq) {
  return { title: 'Repay to stay safe', body: 'Health ' + fmt.health(h) + '.' + (liq ? ` Liquidation at ${liq.symbol} ${fmt.price(liq.price)}.` : '') };
}

export function distanceBand(d, l, prev) {
  const raw = d < l.dist_second ? 2 : d < l.dist_first ? 1 : 0;
  if (raw >= prev) return raw;
  const held = d < l.dist_second + REARM_DIST ? 2 : d < l.dist_first + REARM_DIST ? 1 : 0;
  return Math.max(raw, Math.min(prev, held));
}

export function checkDistance(w, d, l, t) {
  const s = { band: w?.band ?? 0, alerted: w?.alerted ?? 0, at: w?.at ?? null };
  if (!Number.isFinite(d)) return { state: s, alert: false };
  s.band = distanceBand(d, l, s.band);
  s.alerted = Math.min(s.alerted, s.band);
  if (!l.perp || s.band <= s.alerted || (s.at != null && t - s.at < DIST_GAP_S)) return { state: s, alert: false };
  s.alerted = s.band;
  s.at = t;
  return { state: s, alert: true };
}

export const distanceCopy = (title, d, liq) => ({ title: fmt.pct1(d) + ' from liquidation', body: `${title.replace('-PERP', '')} liquidates at ${fmt.price(liq)}. Add margin or close.` });

export function positionExtras(row, price, l, amounts) {
  const sign = row.side === 'long' ? 1 : -1;
  const pnl = sign * row.notional * (price / row.entry - 1), margin = row.notional / row.leverage;
  return { pnl: Math.round(pnl * 100) / 100, roe: margin > 0 ? Math.round((pnl / margin) * 1e4) / 1e4 : 0, warn: l.dist_first, amounts: !!amounts };
}

// Jupiter Perps accounts: request closes once the keeper acts; Position.sizeUsd (u64, 6 decimals) at 161 and price at 153.
export function readU64(b, o) {
  let v = 0;
  for (let i = 7; i >= 0; i--) v = v * 256 + b[o + i];
  return v;
}

export function keeperResult(row, requestData, positionData) {
  if (requestData) return null;
  const size = positionData && positionData.length >= 177 ? readU64(positionData, 161) / 1e6 : 0;
  const price = positionData && positionData.length >= 177 ? readU64(positionData, 153) / 1e6 : 0;
  if (size > row.size_before + 0.5) return { filled: true, title: 'Opened ' + row.name, body: 'Filled at ' + fmt.price(price) + '.' };
  return { filled: false, title: 'Order not filled', body: 'The keeper did not fill it. Your collateral is back.' };
}

// PREDICT Market: end_ts i64 at 184, resolved u8 at 312, winning_side u8 at 313 (1 YES, 2 NO).
export function market(data) {
  if (!data || data.length < 380) return null;
  const end = readU64(data, 184);
  return { endTS: end > 2 ** 62 ? 0 : end, resolved: data[312] !== 0, winner: data[313] === 1 ? 'YES' : data[313] === 2 ? 'NO' : null };
}

export function shortName(n) {
  let s = String(n ?? '').trim().replace(/[?\s]+$/, '').replace(/^Will /i, '').replace(/ \d{1,2}:\d{2}( UTC)?$/, '');
  return s || String(n ?? '');
}

export function predictAlerts(held, chain, watch, l, t, amounts) {
  const w = { resolved: { ...(watch?.resolved ?? {}) }, stuck: { ...(watch?.stuck ?? {}) } };
  const out = [];
  for (const h of held) {
    const m = chain[h.market];
    if (!m) continue;
    const was = w.resolved[h.market];
    w.resolved[h.market] = m.resolved;
    if (m.resolved && was === false && m.winner && l.predict) {
      if (h.yes > 0 && h.no > 0) out.push({ key: 'predict-' + h.market, title: 'Settled by the creator', body: `${String(h.name).trim()} ${m.winner} won.` });
      else {
        const side = h.yes > 0 ? 'YES' : 'NO', n = h.yes > 0 ? h.yes : h.no;
        out.push(side === m.winner
          ? { key: 'predict-' + h.market, title: `${m.winner} won: ${shortName(h.name)}`, body: amounts ? `Claim ${fmt.usd(n)} in Predict.` : 'Claim in Predict.' }
          : { key: 'predict-' + h.market, title: `${m.winner} won: ${shortName(h.name)}`, body: `Your ${amounts ? fmt.qty(n) + ' ' : ''}${side} shares paid $0.` });
      }
    }
    const pair = Math.min(h.yes, h.no), last = w.stuck[h.market];
    if (l.predict && !m.resolved && pair > 0 && m.endTS > 0 && t - m.endTS >= l.redeem_days * 86400 && (last == null || t - last >= STUCK_REPEAT_S)) {
      w.stuck[h.market] = t;
      const days = Math.floor((t - m.endTS) / 86400);
      out.push({ key: 'stuck-' + h.market, title: days === 1 ? '1 day without a result' : `${days} days without a result`, body: `Redeem your pair in ${shortName(h.name)}${amounts ? ' for ' + fmt.usd(pair) : ''}.` });
    }
  }
  return { watch: w, alerts: out };
}

export function quiet(row, t) {
  const q = row.quiet ? JSON.parse(row.quiet) : null;
  if (!Array.isArray(q) || q.length !== 2 || q[0] === q[1]) return false;
  const m = (((Math.floor(t / 60) + (row.tz ?? 0)) % 1440) + 1440) % 1440;
  return q[0] < q[1] ? m >= q[0] && m < q[1] : m >= q[0] || m < q[1];
}

export function alertPayload(a, t, isQuiet) {
  return { aps: { alert: { title: a.title, body: a.body }, 'thread-id': a.thread ?? 'live', 'interruption-level': isQuiet ? 'passive' : 'active', ...(isQuiet ? {} : { sound: 'default' }), timestamp: t } };
}
