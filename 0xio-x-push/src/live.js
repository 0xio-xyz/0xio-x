// Lend health and Earn rates, perp liquidation distance, Jupiter keeper and trigger results, Velocity orders, Predict resolution and countdown, with the user's own levels.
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
  qty: (q, d = 2) => group(q, d).replace(/\.?0+$/, ''),
  apy: (x) => (Math.abs(x * 100) < 0.005 ? '0%' : (x < 0 ? '-' : '') + Math.abs(x * 100).toFixed(2) + '%'),
  signed: (v) => (Math.abs(v) < 0.005 ? '$0' : (v < 0 ? '-$' : '+$') + group(Math.abs(v), 2)),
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

// Earn rate move: XKit RateWatch. A deposit's rate is compared with the base it had when last alerted, at most one alert a day.
export const RATE_GAP_S = 86400;

export function checkRate(w, supplied, l, t) {
  const keys = new Set(supplied.map((s) => s.key));
  const base = Object.fromEntries(Object.entries(w?.base ?? {}).filter(([k]) => keys.has(k)));
  let at = w?.at ?? null, hit = null;
  for (const s of supplied) {
    if (!Number.isFinite(s.apy)) continue;
    const b = base[s.key];
    if (b == null) {
      base[s.key] = s.apy;
      continue;
    }
    if (hit || Math.abs(s.apy - b) < l.rate_move - 1e-12 || (at != null && t - at < RATE_GAP_S)) continue;
    hit = { key: s.key, symbol: s.symbol, apy: s.apy, was: b };
  }
  if (!hit || !l.rate || !l.lend) return { state: { base, at }, hit: null };
  base[hit.key] = hit.apy;
  at = t;
  return { state: { base, at }, hit };
}

export function rateCopy(h, best) {
  const tail = best && best.apy > h.apy ? ` ${best.symbol} earns ${fmt.apy(best.apy)} today.` : '';
  return { key: 'rate-' + h.symbol, title: `${h.symbol} now earns ${fmt.apy(h.apy)}`, body: `${h.apy < h.was ? 'Down' : 'Up'} from ${fmt.apy(h.was)}.${tail}` };
}

// KaminoPosition.netAPY: earned on deposits minus paid on borrows, over the deposited value. Null until every holding has a rate.
export function lendRates(holdings, prices, rateOf) {
  let dep = 0, earn = 0, paid = 0;
  for (const h of holdings) {
    const p = h.stable ? 1 : prices?.[h.symbol]?.price, r = rateOf(h);
    if (!(p > 0) || !r) return null;
    const v = h.amount * p;
    if (h.borrowed) paid += v * r.borrow;
    else (dep += v), (earn += v * r.supply);
  }
  return dep > 0 ? { net: (earn - paid) / dep, earn: earn / dep } : null;
}

// Predict countdown: XKit PredictWatch.countdown, started by push lead_hours before the soonest held market closes.
export function countdownPick(held, l, t, skip) {
  if (!l.predict) return null;
  const lead = l.lead_hours * 3600;
  return held.filter((h) => t < h.end_ts && t >= h.end_ts - lead && !skip.has(h.id)).sort((a, b) => a.end_ts - b.end_ts)[0] ?? null;
}

export function countdownState(h, chance, t) {
  const side = h.yes >= h.no ? 'yes' : 'no', shares = side === 'yes' ? h.yes : h.no;
  return { name: h.name, chance, side, shares, value: Math.round((h.yes * chance + h.no * (1 - chance)) * 100) / 100, endTS: h.end_ts, phase: 'open', claim: 0, amounts: true, asOf: t };
}

export function countdownCopy(h, t) {
  const hours = Math.max(1, Math.ceil((h.end_ts - t) / 3600));
  return { title: shortName(h.name), body: hours === 1 ? 'Closes in 1 hour.' : `Closes in ${hours} hours.` };
}

export function predictStart(state, t, attributes, alert, isQuiet) {
  return { aps: { timestamp: t, event: 'start', 'content-state': state, 'stale-date': state.endTS, 'attributes-type': 'PredictActivity', attributes,
    alert: { ...alert, ...(isQuiet ? {} : { sound: 'default' }) } } };
}

export function end(state, t) {
  return { aps: { timestamp: t, event: 'end', 'content-state': state, 'dismissal-date': t + 15 * 60 } };
}

// Jupiter keeper for a decrease: filled when the request closed and the position shrank. The position keeps its entry price, so no fill price is shown.
export function closeResult(row, requestData, position) {
  if (requestData) return null;
  const size = position?.size ?? 0;
  if (size < row.size_before - 0.5) return { filled: true, closed: size < 0.5, title: 'Closed ' + row.name, body: 'Filled.' };
  return { filled: false, title: 'Order not filled', body: 'The keeper did not fill it. Your position is unchanged.' };
}

const triggerName = (k) => (k === 'tp' ? 'Take profit' : 'Stop loss');
const pnl = (side, size, entry, px) => (side === 'long' ? 1 : -1) * size * (px - entry);

// Jupiter take profit or stop loss: the request closes when the keeper fills it or when it is cancelled. Copy as XKit AlertEvent.trigger.
// A shrink while the mark is away from the trigger is the user closing in the app; nothing is sent then.
export function triggerResult(row, requestData, position, mark) {
  if (requestData) return null;
  const size = position?.size ?? 0;
  const key = (row.kind === 'tp' ? 'tp-' : 'sl-') + row.symbol;
  if (size < row.size_before - 0.5) {
    if (!(mark > 0)) return { wait: true };
    const up = (row.kind === 'tp') === (row.side === 'long');
    if (up ? mark < row.price * 0.995 : mark > row.price * 1.005) return { silent: true, closed: size < 0.5 };
    const closedUsd = Math.min(row.size_before - size, row.size_before);
    return { filled: true, closed: size < 0.5, key, title: `${triggerName(row.kind)} at ${fmt.price(row.price)}`, body: `Closed ${row.name} for ${fmt.signed(pnl(row.side, closedUsd / row.entry, row.entry, row.price))}.` };
  }
  return { filled: false, key, title: `${triggerName(row.kind)} cancelled`, body: `${row.name} at ${fmt.price(row.price)}.` };
}

// Velocity: orders and positions from the User account, diffed against the last read. An order that left the book filled when its
// market's position moved its way, else it was cancelled or expired. Orders the app cancelled itself are in `ignore`.
export const IGNORE_S = 10 * 60;

export function velocityEvents(watch, user, markets, t) {
  const next = { o: user.orders, p: user.perp, ign: Object.fromEntries(Object.entries(watch?.ign ?? {}).filter(([, at]) => t - at < IGNORE_S)) };
  if (!watch?.o) return { watch: next, events: [] };
  const gone = Object.entries(watch.o).filter(([id]) => !user.orders[id] && next.ign[id] == null).map(([, o]) => o);
  const events = [];
  for (const m of new Set(gone.map((o) => o.m))) {
    const mk = markets[m] ?? {}, symbol = mk.symbol ?? 'PERP';
    const was = watch.p?.[m] ?? { base: 0, quote: 0, entry: 0 }, now = user.perp[m] ?? { base: 0, quote: 0, entry: 0 };
    const db = now.base - was.base, exit = db ? (Math.abs(now.quote - was.quote) / Math.abs(db)) * 1e9 : 0;
    const price = (o) => (o.k === 2 || o.k === 3 ? o.tp : o.p);
    const fill = gone.filter((o) => o.m === m && db * (o.short ? -1 : 1) > 0).sort((a, b) => Math.abs(price(a) - exit) - Math.abs(price(b) - exit))[0];
    const name = mk.name || `${symbol} ${was.base < 0 ? 'short' : 'long'}`;
    for (const o of gone.filter((x) => x.m === m)) {
      const trigger = o.k === 2 || o.k === 3, kind = trigger ? (o.short === o.above ? 'tp' : 'sl') : null;
      if (o === fill && trigger) {
        const px = o.tp / 1e6, size = Math.min(Math.abs(was.base), Math.abs(db)) / 1e9;
        const entry = was.base ? Math.abs(was.entry) / 1e6 / (Math.abs(was.base) / 1e9) : px;
        events.push({ market: m, closed: now.base === 0, trigger: kind, key: kind + '-' + symbol, title: `${triggerName(kind)} at ${fmt.price(px)}`,
          body: `Closed ${name} for ${fmt.signed(pnl(was.base < 0 ? 'short' : 'long', size, entry, px))}.` });
      } else if (o === fill) {
        events.push({ market: m, closed: now.base === 0, key: 'fill-' + symbol, title: `${o.short ? 'Short' : 'Long'} ${symbol} filled`, body: `${fmt.qty(Math.abs(db) / 1e9, 4)} ${symbol} at ${fmt.usd(o.p / 1e6)}` });
      } else if (fill && now.base === 0) {
        continue;
      } else if (trigger) {
        events.push({ market: m, closed: false, key: kind + '-' + symbol, title: `${triggerName(kind)} cancelled`, body: `${name} at ${fmt.price(o.tp / 1e6)}.` });
      } else if (o.k === 1 && o.mx > 0 && t >= o.mx) {
        events.push({ market: m, closed: false, key: 'fail-' + symbol, title: `${symbol} limit not filled`, body: `Expired at ${fmt.usd(o.p / 1e6)}` });
      }
    }
  }
  return { watch: next, events };
}

// World market from the rpc Worker's /v1/world/market/{ticker}: closeTime in seconds, prices 0 to 1. Same as XKit World/World.swift.
export function worldMarket(m) {
  if (!m || typeof m !== 'object') return null;
  const n = (v) => {
    const x = typeof v === 'string' ? Number(v) : v;
    return typeof x === 'number' && Number.isFinite(x) && x >= 0 && x <= 1 ? x : null;
  };
  const mid = (b, a) => (b != null && a != null ? (b + a) / 2 : b ?? a);
  const y = mid(n(m.yesBid), n(m.yesAsk)), no = mid(n(m.noBid), n(m.noAsk));
  const close = Number(m.closeTime);
  const yes = y != null ? y : no != null ? 1 - no : null;
  return { live: m.status === 'active', closeTS: Number.isFinite(close) && close > 0 ? (close > 1e12 ? Math.floor(close / 1000) : close) : null, yes: yes == null ? null : Math.round(yes * 1e6) / 1e6 };
}
