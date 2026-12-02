export const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
export const CODE_LENGTH = 8;

const LIMIT = 256 - (256 % ALPHABET.length);

export function generateCode(random = (b) => crypto.getRandomValues(b)) {
  let out = '';
  const buf = new Uint8Array(16);
  while (out.length < CODE_LENGTH) {
    random(buf);
    for (const b of buf) {
      if (b >= LIMIT) continue;
      out += ALPHABET[b % ALPHABET.length];
      if (out.length === CODE_LENGTH) break;
    }
  }
  return out;
}

export function normalizeCode(input) {
  if (typeof input !== 'string' || input.length > 64) return '';
  let out = '';
  for (const ch of input.toUpperCase()) if (ALPHABET.includes(ch)) out += ch;
  return out;
}

export const isCode = (c) => typeof c === 'string' && c.length === CODE_LENGTH && [...c].every((ch) => ALPHABET.includes(ch));

export const formatCode = (c) => c.slice(0, 4) + '-' + c.slice(4);
