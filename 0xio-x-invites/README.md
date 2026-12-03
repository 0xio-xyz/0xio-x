# 0xio X invites

The invite service behind the invite-only launch of 0xio X. Every account needs an invite code, each code works for exactly one user, every new user gets 3 codes, and the server records who invited whom.

It is a plain JavaScript Cloudflare Worker with no runtime dependencies and one D1 database (`0xio-x-invites`). The app talks to it with the user's Privy access token.

Bindings: a D1 database bound as `DB`. Vars: `PRIVY_APP_ID_PROD` and `PRIVY_APP_ID_DEV`, the accepted token audiences.

## Install

```sh
npm install
npx wrangler@4 dev
```

Secrets: `ADMIN_TOKEN` and `RATE_SALT`, in `.dev.vars` locally.

## Contribution

1. Run locally as above.
2. Mint a test code with `POST /admin/root-codes` and the `ADMIN_TOKEN` from `.dev.vars`.
3. Deploy as below.

## API

User routes take `Authorization: Bearer <Privy access token>` and JSON bodies. Every answer is JSON with a `status`.

| Route | Body | Answers |
| --- | --- | --- |
| `POST /v1/check` | `{"code"}` | `ok` with `invited_by`, or `invalid`, `used`, `expired`, `revoked` |
| `POST /v1/redeem` | `{"code", "address"}` | as check; `address` is the user's Solana wallet (base58, 32 to 44 characters), else `400 invalid_address`, or `403 wrong_address` when the token lists the user's wallets and it is not one of them. Idempotent for a user who already joined |
| `GET /v1/me` | | `joined`, `invited_by`, `address` and `codes` (each `code`, `state` `available`, `used`, `expired` or `revoked`, and `used_by`) |
| `POST /v1/profile` | | `410 gone`; names and pictures are no longer stored |
| `POST /admin/root-codes` | `{"count", "note", "expires_days", "multi"}` | team codes, admin token |
| `POST /admin/revoke` | `{"code"}` | `ok`, `invalid`, `revoked` or `used`, admin token |
| `GET /admin/stats` | | user and code counts, admin token |
| `GET /health` | | `ok` |

`invited_by` and `used_by` are `{"address": "<base58>"}` or `{"team": true}` for team codes. Codes come back as `XXXX-XXXX`; any input form is accepted. `401 unauthorized` means the token is missing or invalid; refresh it and retry once. `429 limited` carries `Retry-After`. A failure is any answer other than `ok`.

## Deploy

```sh
npx wrangler@4 deploy
```

Secrets live in `.dev.vars` locally and in Cloudflare secrets in production, set once with `wrangler secret put` from a generated value, never typed or printed:

```sh
openssl rand -hex 32 | tr -d '\n' | npx wrangler@4 secret put RATE_SALT
openssl rand -hex 32 | tr -d '\n' | npx wrangler@4 secret put ADMIN_TOKEN
```

The worker runs on workers.dev only.

## Architecture

```
  0xio X app                         invites worker                     D1 0xio-x-invites
 +-----------+  Bearer Privy JWT   +---------------------+   batch    +------------------+
 | sign in   | ------------------> | jwt.js    verify    | ---------> | users            |
 | code entry|  /v1/check          | limits.js 429       |            | codes            |
 | address   |  /v1/redeem         | index.js  routes    | <--------- | hits             |
 +-----------+  /v1/me             +---------------------+            +------------------+
                                          |  JWKS (cached)
 owner  ---- Bearer ADMIN_TOKEN --->  /admin/*     auth.privy.io/api/v1/apps/<app id>/jwks.json
```

## Auth (`src/jwt.js`)

Privy access tokens are ES256 JWTs. The worker checks the signature against the app's public key set from `https://auth.privy.io/api/v1/apps/<app id>/jwks.json`, cached for an hour and fetched again when an unknown key id appears (at most once a minute). It requires issuer `privy.io`, an audience equal to `PRIVY_APP_ID_PROD` or `PRIVY_APP_ID_DEV`, an expiry in the future and a `did:privy:` subject. The subject is the user id. The Privy app secret is never used.

## Codes (`src/codes.js`)

Eight characters from the 31 character alphabet `ABCDEFGHJKMNPQRSTUVWXYZ23456789` (no 0, O, 1, I or L), shown as `XXXX-XXXX`. They come from `crypto.getRandomValues` with rejection sampling, so every character is equally likely. Input is uppercased and every character outside the alphabet (spaces and dashes included) is dropped.

## Redeem (`src/index.js`)

Redeeming is one D1 batch, which runs as a transaction:

1. a conditional `UPDATE` that claims the code only while it is active, unused, unexpired and owned by someone else;
2. the `users` row, inserted only if the code is now used by this user;
3. the 3 new codes, inserted only if that row exists.

The worker reads the update's change count; anything other than 1 means another user won the race and the answer is `used`. A user who already joined gets their existing state back, and the same user redeeming two codes at once joins once (the second batch fails on the `users` key and rolls back).

Root codes are owned by the user `root` and minted with `/admin/root-codes`. Their inviter shows as `{"team": true}`, which the app labels 0xio X.

## Limits (`src/limits.js`)

- 120 requests per minute per IP on every route except `/health`.
- Failed `check` or `redeem` answers (anything but `ok`): 10 per user and 30 per IP per hour. Wrong admin tokens count against the IP.
- Over a limit the answer is `429 {"status":"limited"}` with `Retry-After`.

Counters live in the `hits` table, keyed by a salted SHA-256 of the IP or user id (`RATE_SALT`), and are swept after their window ends.

## Data

- `users`: Privy user id, inviter user id and code, the Solana wallet address recorded at redeem, join time. The old `display_name` and `avatar_seed` columns stay in the table but are never read or written.
- `codes`: code, owner, creation time, `active` or `revoked`, optional expiry, who used it and when, optional admin note.

No emails are stored.
