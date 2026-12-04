const TICKER = /^[A-Z0-9][A-Z0-9._-]{0,79}$/;
const PRICE = /^(?:0(?:\.\d{1,12})?|1(?:\.0{1,12})?)$/;
export const MAX_TICKERS = 50;
const MAX_FRAME = 4096;
const CLIENT_PER_MINUTE = 30;
const IDLE_MS = 10 * 60 * 1000;

export const seriesOf = (t) => (typeof t === 'string' ? t.split('-')[0] : '');

export function clientFrame(text, subscribed, allowed) {
  if (typeof text !== 'string' || text.length > MAX_FRAME) return null;
  let m;
  try {
    m = JSON.parse(text);
  } catch {
    return null;
  }
  if (!m || typeof m !== 'object' || Array.isArray(m)) return null;
  if (m.type !== 'subscribe' && m.type !== 'unsubscribe') return null;
  if (m.channel !== 'world_prices' || !Array.isArray(m.tickers) || m.tickers.length === 0 || m.tickers.length > MAX_TICKERS) return null;
  if (Object.keys(m).some((k) => !['type', 'channel', 'tickers'].includes(k))) return null;
  const tickers = [...new Set(m.tickers)].filter((t) => typeof t === 'string' && TICKER.test(t) && allowed(seriesOf(t)));
  if (tickers.length === 0) return null;
  if (m.type === 'subscribe') {
    const next = new Set([...subscribed, ...tickers]);
    if (next.size > MAX_TICKERS) return null;
    for (const t of tickers) subscribed.add(t);
  } else {
    for (const t of tickers) subscribed.delete(t);
  }
  return JSON.stringify({ type: m.type, channel: 'world_prices', tickers });
}

export function upstreamFrame(text, subscribed) {
  if (typeof text !== 'string' || text.length > MAX_FRAME) return null;
  let m;
  try {
    m = JSON.parse(text);
  } catch {
    return null;
  }
  if (!m || m.channel !== 'world_prices' || m.type !== 'ticker' || !subscribed.has(m.market_ticker)) return null;
  const out = { channel: 'world_prices', type: 'ticker', market_ticker: m.market_ticker };
  for (const k of ['yes_bid', 'yes_ask', 'no_bid', 'no_ask']) {
    const v = m[k];
    if (v === null || v === undefined) out[k] = null;
    else if (typeof v === 'string' && PRICE.test(v)) out[k] = v;
    else return null;
  }
  return JSON.stringify(out);
}

export function pipe({ client, upstream, allowed, now }) {
  const subscribed = new Set();
  let window = now(), count = 0, closed = false, last = now();
  const close = (code, reason) => {
    if (closed) return;
    closed = true;
    try { client.close(code, reason); } catch {}
    try { upstream.close(code, reason); } catch {}
  };
  client.addEventListener('message', (e) => {
    const t = now();
    if (t - window >= 60_000) { window = t; count = 0; }
    if (++count > CLIENT_PER_MINUTE) return close(1008, 'rate limited');
    const f = clientFrame(typeof e.data === 'string' ? e.data : null, subscribed, allowed);
    if (!f) return close(1008, 'bad frame');
    last = t;
    try { upstream.send(f); } catch { close(1011, 'upstream'); }
  });
  upstream.addEventListener('message', (e) => {
    if (now() - last > IDLE_MS) return close(1000, 'idle');
    const f = upstreamFrame(typeof e.data === 'string' ? e.data : null, subscribed);
    if (f) try { client.send(f); } catch { close(1011, 'client'); }
  });
  for (const ws of [client, upstream]) {
    ws.addEventListener('close', () => close(1000, 'closed'));
    ws.addEventListener('error', () => close(1011, 'error'));
  }
  return { subscribed, close };
}
