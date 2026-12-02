export const FAIL_USER = 10;
export const FAIL_IP = 30;
export const FAIL_WINDOW = 3600;
export const IP_RATE = 120;
export const IP_WINDOW = 60;

async function hash(salt, v) {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(salt + '|' + v));
  return btoa(String.fromCharCode(...new Uint8Array(d))).slice(0, 32);
}

export function limiter(db, salt) {
  const key = async (kind, v, span, now) => {
    const w = Math.floor(now / span);
    return { k: kind + ':' + (await hash(salt, v)) + ':' + w, exp: (w + 1) * span, retry: (w + 1) * span - now };
  };
  const bump = (k, exp) => db.prepare('INSERT INTO hits (k, n, exp) VALUES (?1, 1, ?2) ON CONFLICT(k) DO UPDATE SET n = n + 1 RETURNING n').bind(k, exp).first('n');
  return {
    async hit(ip, now) {
      const { k, exp, retry } = await key('r', ip, IP_WINDOW, now);
      const n = await bump(k, exp);
      return n > IP_RATE ? retry : 0;
    },
    async blocked(user, ip, now) {
      const u = await key('fu', user, FAIL_WINDOW, now), i = await key('fi', ip, FAIL_WINDOW, now);
      const { results } = await db.prepare('SELECT k, n FROM hits WHERE k IN (?1, ?2)').bind(u.k, i.k).all();
      const n = Object.fromEntries(results.map((r) => [r.k, r.n]));
      return (n[u.k] ?? 0) >= FAIL_USER || (n[i.k] ?? 0) >= FAIL_IP ? u.retry : 0;
    },
    async fail(user, ip, now) {
      const i = await key('fi', ip, FAIL_WINDOW, now);
      const stmts = [db.prepare('INSERT INTO hits (k, n, exp) VALUES (?1, 1, ?2) ON CONFLICT(k) DO UPDATE SET n = n + 1').bind(i.k, i.exp)];
      if (user) {
        const u = await key('fu', user, FAIL_WINDOW, now);
        stmts.push(db.prepare('INSERT INTO hits (k, n, exp) VALUES (?1, 1, ?2) ON CONFLICT(k) DO UPDATE SET n = n + 1').bind(u.k, u.exp));
      }
      await db.batch(stmts);
    },
    async ipBlocked(ip, now) {
      const i = await key('fi', ip, FAIL_WINDOW, now);
      const n = await db.prepare('SELECT n FROM hits WHERE k = ?1').bind(i.k).first('n');
      return (n ?? 0) >= FAIL_IP ? i.retry : 0;
    },
    sweep(now) {
      return db.prepare('DELETE FROM hits WHERE exp < ?1').bind(now).run();
    },
  };
}
