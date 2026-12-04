// Account layouts read on the server; offsets match XKit Lend/Kamino.swift, Perp/JupiterChain.swift and Perp/VelocityChain.swift.

const B58 = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

export function b58(bytes) {
  const digits = [];
  for (const byte of bytes) {
    let carry = byte;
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
  for (let i = 0; i < bytes.length && bytes[i] === 0; i++) out += '1';
  for (let i = digits.length - 1; i >= 0; i--) out += B58[digits[i]];
  return out;
}

const u16 = (d, o) => d[o] | (d[o + 1] << 8);
const u32 = (d, o) => (d[o] | (d[o + 1] << 8) | (d[o + 2] << 16)) + d[o + 3] * 2 ** 24;
export const u64 = (d, o) => u32(d, o) + u32(d, o + 4) * 2 ** 32;
const i64 = (d, o) => {
  const hi = u32(d, o + 4);
  return u32(d, o) + (hi >= 2 ** 31 ? hi - 2 ** 32 : hi) * 2 ** 32;
};
const same = (d, disc) => disc.every((b, i) => d[i] === b);

// Kamino Reserve: Scaled fractions are u128 with 60 fraction bits.
const RESERVE_DISC = [43, 242, 204, 202, 26, 247, 59, 127];
export const RESERVE_SIZE = 8624;
const SLOTS_PER_YEAR = 63_072_000;
const SECONDS_PER_YEAR = 31_536_000;
const sf = (d, o) => (u64(d, o + 8) * 2 ** 64 + u64(d, o)) / 2 ** 60;

export const apy = (apr, perSecond) => {
  const n = perSecond ? SECONDS_PER_YEAR : SLOTS_PER_YEAR;
  return Math.pow(1 + apr / n, n) - 1;
};

export function reserve(d) {
  if (!d || d.length < RESERVE_SIZE || !same(d, RESERVE_DISC)) return null;
  const supply = Math.max(0, u64(d, 224) + sf(d, 232) - sf(d, 344) - sf(d, 360) - sf(d, 376));
  const borrowed = sf(d, 232);
  const util = supply > 0 ? Math.min(1, borrowed / supply) : 0;
  const curve = Array.from({ length: 11 }, (_, i) => [u32(d, 4920 + 8 * i), u32(d, 4924 + 8 * i)]);
  const u = util * 10_000;
  let rate = curve[10][1];
  for (let i = 1; i < curve.length; i++) {
    if (u > curve[i][0]) continue;
    const [ua, ra] = curve[i - 1], [ub, rb] = curve[i], span = ub - ua;
    rate = span > 0 ? ra + ((u - ua) / span) * (rb - ra) : rb;
    break;
  }
  const curveRate = rate / 10_000, perSecond = d[4865] === 1;
  const name = new TextDecoder().decode(d.subarray(5032, 5064)).replace(/\0[\s\S]*$/, '');
  return {
    name,
    active: d[4856] === 0,
    supply: apy(util * curveRate * (1 - d[4870] / 100), perSecond),
    borrow: apy(curveRate + u16(d, 4858) / 10_000, perSecond),
  };
}

// Jupiter Perps Position.sizeUsd (u64, 6 decimals) at 161 and price at 153; a closed position keeps its account at size 0.
const POSITION_DISC = [170, 188, 143, 228, 122, 64, 247, 208];
export function jupiterPosition(d) {
  if (!d || d.length < 177 || !same(d, POSITION_DISC)) return null;
  return { size: u64(d, 161) / 1e6, price: u64(d, 153) / 1e6 };
}

// Jupiter PositionRequest: change u8 at 200 (1 increase, 2 decrease).
const REQUEST_DISC = [12, 38, 250, 199, 46, 154, 32, 216];
export function jupiterRequest(d) {
  if (!d || d.length < 203 || !same(d, REQUEST_DISC)) return null;
  return { decrease: d[200] === 2 };
}

// Velocity User: authority at 8, 8 perp positions of 80 bytes at 424, 32 orders of 104 bytes at 1064; base 1e9, quote and prices 1e6.
const USER_DISC = [159, 117, 95, 227, 239, 151, 58, 236];
export const VELOCITY_USER_SIZE = 8 + 4488;
export function velocityUser(d) {
  if (!d || d.length < VELOCITY_USER_SIZE || !same(d, USER_DISC)) return null;
  const perp = {};
  for (let i = 0; i < 8; i++) {
    const o = 424 + i * 80, base = i64(d, o + 8), quote = i64(d, o + 16);
    if (base !== 0 || quote !== 0) perp[u16(d, o + 76)] = { base, quote, entry: i64(d, o + 32) };
  }
  const orders = {};
  for (let i = 0; i < 32; i++) {
    const o = 1064 + i * 104;
    if (d[o + 86] !== 1 || d[o + 88] !== 1) continue;
    orders[u32(d, o + 80)] = {
      m: u16(d, o + 84), k: d[o + 87], short: d[o + 91] === 1, b: u64(d, o + 16), f: u64(d, o + 24),
      p: u64(d, o + 8), tp: u64(d, o + 40), above: d[o + 95] === 0 || d[o + 95] === 2, ro: d[o + 92] !== 0, mx: i64(d, o + 64),
    };
  }
  return { authority: b58(d.subarray(8, 40)), perp, orders };
}
