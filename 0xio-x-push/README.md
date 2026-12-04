# 0xio X push

The Live Activity sender behind the 0xio X islands: Leverage odds, Crowding and Solana money flow. Every minute it reads the prices Worker (odds each minute, crowding and flow on alternate minutes), decides what changed enough to be worth a push, and sends APNs Live Activity updates: broadcasts on channels for the market islands, and device pushes for a user's own position.

It is a plain JavaScript Cloudflare Worker with no runtime dependencies, one D1 database (`0xio-x-push`) and a cron trigger. All market data comes from CoinGecko through `0xio-x-prices` (`/v1/odds`, `/v1/crowding`, `/v1/flow`).

## Install

```sh
npm install
npx wrangler@4 dev --test-scheduled
```

Secrets: `ADMIN_TOKEN`, `APNS_KEY_ID` and `APNS_KEY_P8`, in `.dev.vars` locally.

`curl "localhost:8787/__scheduled?cron=*+*+*+*+*"` runs one cron tick. Without `APNS_KEY_P8` and `APNS_KEY_ID` the tick reads the feeds and decides, but every send fails.

## Contribution

1. Run locally as above and trigger a tick.
2. `src/odds.js` is a byte copy of the prices Worker's; change it there first and copy it over.
3. Deploy as below.

## API

App routes take `Authorization: Bearer <Privy access token>`.

| Route | Body | Purpose |
| --- | --- | --- |
| `GET /v1/channels?bundle=&env=` | | the broadcast channel ids, `{"channels": {"odds:SOL:10": "<id>", ...}}`, no auth |
| `POST /v1/register` | position: `{"kind":"position","device","bundle","env","network","address","position","asset","side","leverage","entry","liq","notional","title","activity_token","start_token"}`; market: `{"kind":"market","device","bundle","env","asset","leverage","side","start_token"}` | store a Live Activity token (at least one token; at most 20 position rows per user) |
| `POST /v1/register` (live) | `alerts`: `{"kind":"alerts","device","bundle","env","network","address","alert_token","levels","amounts","quiet","tz"}`; `lend`: `holdings` (symbol, amount, borrowed, stable, weight), `net_apy`, `activity_token`; `predict`: `held` (market, name, end_ts, yes, no); `keeper`: `request`, `position`, `size_before`, `symbol`, `name` | alert levels and what to watch, keyed by network, address and device (keeper rows by request too, at most 10 per user) |
| `POST /v1/unregister` | `{"kind":"position"\|"market"\|"alerts"\|"lend"\|"predict"\|"keeper"\|"all","device", ...}` | remove the caller's rows |
| `POST /admin/channels`, `/admin/channels/import` | `{"bundle","env"}` | create or import channels, admin token |
| `GET /health` | | whether the APNs key is set |

Activity types (`OddsActivity`, `PositionActivity`, `CrowdingActivity`, `FlowActivity`) carry `asOf` as Unix seconds. Answers are `200 ok`, `400 invalid`, `401 unauthorized`, `403 forbidden` (the row belongs to another user) and `409 limit`.

## Deploy

Secrets live in `.dev.vars` locally and in Cloudflare secrets in production. One time:

```sh
openssl rand -hex 32 | tr -d '\n' | npx wrangler@4 secret put ADMIN_TOKEN
npx wrangler@4 secret put APNS_KEY_ID            # the 10 character key id of the new APNs key
npx wrangler@4 secret put APNS_KEY_P8 < /path/to/AuthKey_<KEYID>.p8
npx wrangler@4 deploy
```

Then create the broadcast channels once per bundle and environment (see Channels). The worker runs on workers.dev only.

## Architecture

```
 0xio-x-prices                        push worker (cron every minute)                     APNs
+--------------+   service binding  +-------------------------------+   HTTP/2     +------------------------+
| /v1/odds     | -----------------> | decide.js   what changed      | -----------> | /4/broadcasts/apps/..  |
| /v1/crowding |                    | apns.js     ES256 JWT, send   |              | /3/device/<token>      |
| /v1/flow     |                    | index.js    routes, tick      |              +------------------------+
+--------------+                    +-------------------------------+
                                       |  D1 0xio-x-push: channels, state, positions, markets
 0xio X app  -- Bearer Privy JWT -->  /v1/register  /v1/unregister  /v1/channels
 owner       -- Bearer ADMIN_TOKEN -> /admin/channels  /admin/channels/import
```

## APNs (`src/apns.js`)

The provider token is an ES256 JWT (`kid` = `APNS_KEY_ID`, `iss` = `APNS_TEAM_ID`, `iat`) signed with WebCrypto from the `.p8` in `APNS_KEY_P8`. It is cached in memory for 50 minutes; Apple wants a new one within the hour and rejects renewals more often than every 20 minutes. An `ExpiredProviderToken` answer renews it once and retries. Device pushes use topic `<bundle>.push-type.liveactivity`; broadcasts use `apns-channel-id`, push type `LiveActivity` and `apns-expiration: 0`, because the channels store no messages (the higher publishing budget). A `410` or `BadDeviceToken` clears the token. Logs carry counts only, never tokens.

## Decisions (`src/decide.js`)

Levels: `lo` under 10 percent (black island), `md` from 10 percent (red number), `hi` from 25 percent (red island). A level only drops a point under its threshold, so values on a line do not flap.

| Feed | Priority 10 | Priority 5 | Otherwise |
| --- | --- | --- | --- |
| Odds (channel per asset and leverage, both sides) | a side crosses up into `md` or `hi`; an alert when it reaches `hi` | a level drops; odds move 0.5 points; price moves 0.2 percent; 10 minute heartbeat | nothing, at most one routine push a minute |
| Position (device) | same as odds, alert on `hi` | same as odds | nothing |
| Crowding (channel per asset) | the read flips to leverage-led; an alert at most every 30 minutes | the read changes back; score moves 5; heartbeat | nothing |
| Money flow (one channel) | a new spike (token or direction); an alert at most every 30 minutes | the lead token changes or its 1h net moves 10 percent, at most every 5 minutes; heartbeat | nothing |

Every update carries `stale-date` 20 minutes ahead. Push to start (priority 10, with an alert) goes out when odds cross into `hi`: to a position whose Live Activity is not running (it asks for a new update token with `input-push-token: 1`), and to every device that subscribed to that market (it joins the channel with `input-push-channel`). Each start has a 6 hour cooldown. One run sends at most `MAX_PUSHES_PER_RUN` (40), in this order: broadcasts, market starts, position crossings, then routine position updates with the oldest sent first. Whatever does not fit waits for the next minute.

## Live alerts (`src/live.js`)

Same maths and copy as XKit `Live/LiveWatch.swift` and `Signals/Alerts.swift`. Levels are clamped and ordered like `LiveLevels` (health 1.05 to 3.00 in 0.05, critical below warning; distance 1% to 20% in 0.5%, second below first; rate move 0.1 to 5 points; countdown 1 to 72 h; redeem 1 to 30 days).

| Watch | Source each minute | Alert |
| --- | --- | --- |
| Lend health | registered holdings times `/v1/prices` (stables at 1), one feed call when any lend row exists | under warning once per 6 h, under critical every 2 h; the health Live Activity gets an update when health moves 0.01 |
| Perp distance | position rows and the odds feed price | entering the first and second level, at most every 30 min, half a point of hysteresis |
| Jupiter keeper | `getMultipleAccounts` on request and position through the rpc Worker, rows 45 s to 15 min old | filled when the request closed and the position grew, else not filled |
| Predict | `getMultipleAccounts` on held markets | resolved (won, lost, or settled for a pair), stuck pairs after the redeem level then every 30 days |

Not watched on the server: the Earn rate move (needs reserve rates, the app checks it on refresh), the Predict countdown start (no push to start token for it; the app starts it on open or background refresh) and take profit or stop loss fills (the app reads them from the closed position).

## Free plan

The Worker fits the Workers Free plan.

| Limit (Free) | Use per cron run |
| --- | --- |
| 50 subrequests (fetch, D1; a D1 batch is one) | 2 feed calls (odds every minute, crowding on even minutes, flow on odd minutes), 3 to 4 D1 reads, 1 D1 batch, a margin of 4 for an APNs token retry, and up to 40 pushes |
| 10 ms CPU | 2 to 5 ms warm in Node with 26 channels and 200 positions, D1 included; the JWT is signed once per 50 minutes (0.08 ms). A cold isolate measured 45 ms in Node, which is JIT warm up; check `cpuTime` in the logs after deploy |
| D1: 100,000 rows written, 5 million read a day | at most 13 state rows and 40 position rows a run; typically under 35,000 rows written a day with 200 positions; reads about (39 + positions) rows a minute |
| Cron triggers | 1 of the account's 5 |

With both bundles live there are 26 broadcast channels; on a busy minute they take most of the 40 and position updates wait a minute. Keep the dev bundle's channels for testing only.

On Workers Paid: raise `MAX_PUSHES_PER_RUN` (subrequests go to 10,000), read all three feeds every minute, and the CPU margin is no longer a concern.

## Channels

Thirteen per bundle and environment: `odds:{BTC,ETH,SOL}:{5,10,20}`, `crowding:{BTC,ETH,SOL}` and `flow:solana`. `POST /admin/channels` with `{"bundle","env"}` creates the missing ones through `api-manage-broadcast.push.apple.com:2196` (sandbox `:2195`). If the Worker cannot reach those ports, create them over HTTP/2 from a Mac and import them with `/admin/channels/import`.

## Data

- `channels`: name, bundle, environment, APNs channel id.
- `state`: last content pushed per channel name, when, and the last alert.
- `positions`: one row per network, address, position and device, with the Privy user id, bundle, environment, asset, side, leverage, entry, liquidation price, notional, title, activity token, push to start token and the last content sent.
- `alerts`, `lend`, `predict`, `keeper`: per network, address and device, the alert token and levels, lend holdings (symbols and amounts only), held Predict markets and pending keeper requests, plus the last alert state.
- `markets`: per device and market (asset, leverage, side), the push to start token and the last start.

Rows are owned by the Privy user that registered them; another user gets `403`. No emails, names or balances are stored.

## Configuration

| Name | Kind | Purpose |
| --- | --- | --- |
| `APNS_KEY_P8` | secret | the `.p8` contents (server only) |
| `APNS_KEY_ID` | secret | the key id |
| `ADMIN_TOKEN` | secret | channel admin |
| `APNS_TEAM_ID` | var | the Apple team id |
| `BUNDLES` | var | the app bundle ids, comma separated |
| `NETWORKS` | var | the networks accepted on register, comma separated |
| `PRIVY_APP_ID_PROD`, `PRIVY_APP_ID_DEV` | var | accepted token audiences |
| `PRICES_URL` | var | fallback when the `PRICES` service binding fails |
| `RPC_URL` | var | fallback when the `RPC` service binding (`0xio-x-rpc`) fails |
| `MAX_PUSHES_PER_RUN` | var | send cap per tick (40 on Free) |
| `PRICES` | service binding | `0xio-x-prices` |
| `DB` | D1 | `0xio-x-push` |
| `IP_LIMIT` | rate limit | 60 requests a minute per IP |
