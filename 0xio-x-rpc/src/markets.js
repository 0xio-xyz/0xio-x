const B58 = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
const B58_INDEX = Object.fromEntries([...B58].map((c, i) => [c, i]));
export const MARKET_SIZE = 443;
const MARKET_DISC = [219, 190, 213, 55, 0, 227, 198, 154];
const FIXED = 2 ** 48;

export function b58encode(bytes) {
  const digits = [];
  for (const b of bytes) {
    let carry = b;
    for (let i = 0; i < digits.length; i++) {
      carry += digits[i] << 8;
      digits[i] = carry % 58;
      carry = (carry / 58) | 0;
    }
    while (carry > 0) {
      digits.push(carry % 58);
      carry = (carry / 58) | 0;
    }
  }
  let out = '';
  for (const b of bytes) {
    if (b !== 0) break;
    out += '1';
  }
  for (let i = digits.length - 1; i >= 0; i--) out += B58[digits[i]];
  return out;
}

export function b58decode(s) {
  const bytes = [];
  for (const c of s) {
    let carry = B58_INDEX[c];
    if (carry === undefined) return null;
    for (let i = 0; i < bytes.length; i++) {
      carry += bytes[i] * 58;
      bytes[i] = carry & 0xff;
      carry >>= 8;
    }
    while (carry > 0) {
      bytes.push(carry & 0xff);
      carry >>= 8;
    }
  }
  for (const c of s) {
    if (c !== '1') break;
    bytes.push(0);
  }
  return Uint8Array.from(bytes.reverse());
}

export function fromBase64(s) {
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function u64(d, o) {
  return new DataView(d.buffer, d.byteOffset + o, 8).getBigUint64(0, true);
}

function i64(d, o) {
  return Number(new DataView(d.buffer, d.byteOffset + o, 8).getBigInt64(0, true));
}

function fixed(d, o) {
  const v = new DataView(d.buffer, d.byteOffset + o, 16);
  const raw = (v.getBigInt64(8, true) << 64n) | v.getBigUint64(0, true);
  return Number(raw) / FIXED;
}

export function decodeMarket(address, d) {
  if (d.length < MARKET_SIZE || MARKET_DISC.some((b, i) => d[i] !== b)) return null;
  const key = (o) => b58encode(d.subarray(o, o + 32));
  const name = d.subarray(315, 379);
  const end = name.indexOf(0);
  return {
    address,
    market_id: u64(d, 40).toString(),
    authority: key(8),
    collateral: key(48),
    vault: key(144),
    start_ts: i64(d, 176),
    end_ts: i64(d, 184),
    l_zero: fixed(d, 192),
    reserve_yes: fixed(d, 208),
    reserve_no: fixed(d, 224),
    last_accrual_ts: i64(d, 240),
    total_lp_shares: fixed(d, 296),
    resolved: d[312] !== 0,
    winning_side: d[313],
    name: new TextDecoder().decode(end < 0 ? name : name.subarray(0, end)),
    yes_mint: key(80),
    no_mint: key(112),
  };
}

export const tokenAmount = (d) => (d && d.length >= 72 ? u64(d, 64) : 0n);

export function compact(m, pool) {
  const { vault, yes_mint, no_mint, ...rest } = m;
  return { ...rest, pool: pool.toString() };
}

export const cursorOf = (m) => `${m.end_ts}.${m.address}`;

export function page(open, cursor, limit) {
  let start = 0;
  if (cursor) {
    const [ts, addr] = cursor.split('.');
    const t = Number(ts);
    start = open.findIndex((m) => m.end_ts > t || (m.end_ts === t && m.address > addr));
    if (start < 0) start = open.length;
  }
  const items = open.slice(start, start + limit);
  return { items, next: start + limit < open.length && items.length ? cursorOf(items[items.length - 1]) : null };
}
