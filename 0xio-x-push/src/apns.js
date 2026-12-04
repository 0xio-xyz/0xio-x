export const HOSTS = {
  sandbox: { push: 'https://api.sandbox.push.apple.com', manage: 'https://api-manage-broadcast.sandbox.push.apple.com:2195' },
  production: { push: 'https://api.push.apple.com', manage: 'https://api-manage-broadcast.push.apple.com:2196' },
};
// Apple rejects a token older than an hour and one refreshed more often than every 20 minutes.
export const TOKEN_TTL_S = 50 * 60;
const TIMEOUT_MS = 8000;

const enc = new TextEncoder();
const b64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const part = (o) => b64url(enc.encode(JSON.stringify(o)));

export async function importP8(pem) {
  const body = String(pem ?? '').replace(/-----(BEGIN|END) PRIVATE KEY-----/g, '').replace(/\s+/g, '');
  if (!body) throw new Error('apns key missing');
  const der = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey('pkcs8', der, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
}

export async function signToken({ key, keyId, teamId, iat }) {
  const input = part({ alg: 'ES256', kid: keyId }) + '.' + part({ iss: teamId, iat });
  const sig = new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(input)));
  return input + '.' + b64url(sig);
}

export function makeApns({ env, fetchImpl = fetch, now = () => Math.floor(Date.now() / 1000) }) {
  let cached = null;
  let keyP = null;

  async function token(force = false) {
    const t = now();
    if (!force && cached && t - cached.iat < TOKEN_TTL_S) return cached.jwt;
    if (!/^[A-Z0-9]{10}$/.test(env.APNS_KEY_ID ?? '') || !/^[A-Z0-9]{10}$/.test(env.APNS_TEAM_ID ?? '')) throw new Error('apns not configured');
    keyP ??= importP8(env.APNS_KEY_P8).catch((e) => {
      keyP = null;
      throw e;
    });
    cached = { iat: t, jwt: await signToken({ key: await keyP, keyId: env.APNS_KEY_ID, teamId: env.APNS_TEAM_ID, iat: t }) };
    return cached.jwt;
  }

  async function call(url, headers, body, method = 'POST') {
    for (let attempt = 0; attempt < 2; attempt++) {
      const res = await fetchImpl(url, {
        method,
        headers: { authorization: 'bearer ' + (await token(attempt > 0)), ...headers, ...(body === undefined ? {} : { 'content-type': 'application/json' }) },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      let reason = null;
      if (!res.ok) {
        try {
          reason = (await res.json())?.reason ?? null;
        } catch {}
        if (res.status === 403 && reason === 'ExpiredProviderToken' && attempt === 0) continue;
      }
      return { status: res.status, reason, headers: res.headers };
    }
  }

  const host = (e) => HOSTS[e] ?? HOSTS.production;

  return {
    token,
    device: ({ env: e, bundle, token: deviceToken, payload, priority }) =>
      call(`${host(e).push}/3/device/${deviceToken}`, {
        'apns-topic': `${bundle}.push-type.liveactivity`,
        'apns-push-type': 'liveactivity',
        'apns-priority': String(priority),
        'apns-expiration': String(now() + 600),
      }, payload),
    alert: ({ env: e, bundle, token: deviceToken, payload, priority = 10, collapse }) =>
      call(`${host(e).push}/3/device/${deviceToken}`, {
        'apns-topic': bundle,
        'apns-push-type': 'alert',
        'apns-priority': String(priority),
        'apns-expiration': String(now() + 3600),
        ...(collapse ? { 'apns-collapse-id': collapse.slice(0, 64) } : {}),
      }, payload),
    broadcast: ({ env: e, bundle, channel, payload, priority }) =>
      call(`${host(e).push}/4/broadcasts/apps/${bundle}`, {
        'apns-channel-id': channel,
        'apns-push-type': 'LiveActivity',
        'apns-priority': String(priority),
        'apns-expiration': '0',
      }, payload),
    createChannel: async ({ env: e, bundle }) => {
      const r = await call(`${host(e).manage}/1/apps/${bundle}/channels`, {}, { 'message-storage-policy': 0, 'push-type': 'LiveActivity' });
      return { ...r, channel: r.status === 201 ? r.headers.get('apns-channel-id') : null };
    },
  };
}

export const deadToken = (r) => r.status === 410 || (r.status === 400 && (r.reason === 'BadDeviceToken' || r.reason === 'DeviceTokenNotForTopic'));
