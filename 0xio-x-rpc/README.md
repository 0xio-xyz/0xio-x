# 0xio X rpc

A Cloudflare Worker that proxies Solana JSON-RPC for the 0xio X iOS app. The provider URL, key included, lives only in the Worker; the app calls `/mainnet` or `/devnet` and never holds a key. Only the methods the app uses get through, with caps on batch, body, keys and transaction size.

Bindings: a rate limit binding `IP_LIMIT`.

## Install

Node 22 or later and a Cloudflare account with Workers.

```sh
npm install
npx wrangler dev
```

Secrets: `RPC_URL_MAINNET` and `RPC_URL_DEVNET`, in `.dev.vars` locally.

The only package is `wrangler`, as a dev dependency. The Worker has no runtime dependencies.

## Contribution

1. Run locally with `npx wrangler dev` and the provider URLs in `.dev.vars`.
2. Send `getLatestBlockhash` to `/devnet` and `/mainnet` and check both answer.
3. Deploy with `npm run deploy`.
4. Open `/health` on the deployed URL and check both networks are listed.

## Architecture

```mermaid
flowchart LR
  App[0xio X app] -->|POST JSON-RPC| W[Worker]
  W --> RL[Per IP limit]
  W --> V[Allowlist and caps]
  V -->|getProgramAccounts| C[Memory cache 15 s]
  V -->|rest| U[Provider RPC per network]
  C -->|miss| U
```

Every request is checked before anything goes upstream. A method outside the allowlist, a capped parameter over its cap or a program that is not allowed gets a JSON-RPC error in its slot and is never forwarded. The rest of a batch goes upstream in one call with an 8 s timeout. The upstream JSON is returned with status 200 and none of its headers; a network failure, a timeout or a body that is not JSON returns `502 {"error":"upstream"}`. Logs carry the network, method names, status and counts, never the provider URL.

## Endpoints

| Path | Method | Returns |
| --- | --- | --- |
| `/mainnet` | `POST` | JSON-RPC 2.0 answer from the mainnet provider |
| `/devnet` | `POST` | JSON-RPC 2.0 answer from the devnet provider |
| `/v1/config?network=mainnet` | `GET` | `{"network","program","fee_wallet","fee_bps"}` for Predict, plus `world: {"program","authority","settlement_mint","router","lander","fee_scale","fee_account","blocked"}` on mainnet (then `private`); `503` when a value is missing or invalid |
| `/v1/perp/book?network=mainnet&market=SOL-PERP` | `GET` | Velocity order book from the public DLOB server (`/l2`, 20 levels, AMM included), trimmed to `{"network","market","bids","asks","oracle","slot","ts"}`, cached 1 s; `503` on a network without `DLOB_URL` |
| `/v1/perp/config?network=devnet` | `GET` | `{"network","program","builder","builder_fee_tenth_bps","blocked"}` for Velocity perps; `blocked` is true for a country in `PERP_BLOCKED_COUNTRIES` or no country; `503` when the network has no perp program or a value is invalid; `private, max-age=300` |
| `/v1/lend?network=devnet` | `GET` | `{"network","program","referrer","markets":[{"address","name","reserves"}],"blocked"}` for Kamino Lend, the first `LEND_MARKETS` market first (named `Main`); with `LEND_LIST_URL` and `LEND_METRICS_URL` (mainnet) the other markets come from Kamino's market list: visible, not curated, run by the same owner as the first market (read on chain), at least `LEND_MIN_SUPPLY_USD` supplied by Kamino's reserve metrics, largest first, at most `LEND_MARKET_LIMIT`, and each checked on chain (Kamino Lend owner, LendingMarket size and discriminator, same market owner); the list is kept 6 h, the last good list is served while Kamino cannot be reached, then the `LEND_MARKETS` markets alone; names are the on chain market names without `Market`; reserves found by getProgramAccounts (Reserve size, market at offset 32, keys only), at most 64 a market, kept 5 min per isolate; `blocked` is true for a country in `LEND_BLOCKED_COUNTRIES` or no country; `503` without a program, a referrer or markets; `no-store` |
| `/v1/markets?network=mainnet` | `GET` | Predict markets, `status` `open` (default, liquid and not ended), `awaiting` (ended, not resolved), `resolved` or `all`; `sort` `ending` (default, end time soonest first) or `new` (start time newest first); `limit` (20, at most 50) and `cursor` to page; each market carries `start_ts`, `yes_mint`, `no_mint`, `initial_price_bps`, `pool` and the `yes_supply` and `no_supply` of its mints; with `wallet`, `held` lists markets outside the filter where it holds YES or NO; program list cached 15 s |
| `/v1/world/events`, `/markets`, `/event/{ticker}`, `/market/{ticker}`, `/market/{ticker}/orderbook`, `/market/{ticker}/percentage-history`, `/market/{ticker}/candlesticks`, `/positions?wallet=`, `/activity?wallet=`, `/categories`, `/tags`, `/search?q=` | `GET` | World metadata API (`https://api.world.xyz/api/v1/...`) with `x-api-key` added here; only listed query keys pass; events and search always nest markets, and list markets drop rules and metadata; series in `WORLD_BLOCKED_CATEGORIES` and titles with war words are removed, a single market or event of one is `404`; cached 2 s (order book), 10 s (wallet, private), 20 s (lists and markets), 60 s (history), 10 min (taxonomy and the series list); `451 {"error":"region"}` for a country in `WORLD_BLOCKED_COUNTRIES` or no country; `503` without the key or the series list |
| `/v1/world/order?userPublicKey=&inputMint=&outputMint=&amount=&slippageBps=` | `GET` | a World order (quote plus an unsigned v0 transaction) from `WORLD_ORDER_URL/order` with the key added here; only those five keys pass (no payout receiver, destination, sponsor or fee override); one of the mints must be YES or NO of an active, allowed World market; our fee (`platformFeeScale`, `feeAccount`) is added only while `WORLD_FEE_ACCOUNT` exists on chain as a CASH account owned by `FEE_WALLET` (checked every 10 min when ready, every minute when missing; never created here); the answer adds `market` and `app_fee` (`{scale, account}` or null); World errors come back as `400 {"error":"order","code"}`; `no-store` |
| `/v1/world/send` | `POST` | `{"transaction": base64}` is forwarded to Lander (`sendTransaction`, base64, `skipPreflight`) only if it is at most 1232 bytes, a v0 message with exactly 2 signers where the second is `WORLD_LANDER_SIGNER` and its slot is empty, slot 0 is a valid ed25519 signature over the message by the first signer, and every program is compute budget, `WORLD_ROUTER`, Token, Token 2022 or the associated token program; answers `{"signature"}`, `400 {"error"}` when refused (never forwarded), `422 {"error":"rejected","signature"}` on a Lander error, `502 {"error":"unclear","signature"}` when the outcome is unknown; shares the per IP send limit |
| `/v1/world/market/{ticker}/trades5m` | `GET` | `{"count","capped","as_of"}`: swaps on that market in the last 5 minutes, from one `trades/by-market` call (250 newest) with the key added here; same series, region and key checks as the other World routes; cached 10 s |
| `/v1/world/ws` | `GET` (WebSocket upgrade) | live World prices: opens World's `world_prices` socket (`WORLD_WS_URL` + `/api/v1/ws`) with `x-api-key` added here and relays it; the client may send only `subscribe` or `unsubscribe` on `world_prices` with up to 50 tickers of allowed series (no `all`), at most 30 frames a minute; only `ticker` frames for subscribed tickers with probability strings come back, trimmed to `market_ticker`, `yes_bid`, `yes_ask`, `no_bid`, `no_ask`; a bad frame closes both sides (1008); `426` without an upgrade, `451` in blocked regions, `502` when World refuses; costs 5 of the per IP limit |
| `/v1/world/img/{path}` | `GET` | a cover image from `WORLD_IMAGE_HOST` (png, jpeg, webp, at most 4 MB), no key sent, cached a day |
| `/health` | `GET` | `{"status":"ok","networks":[...]}`, only networks with a configured provider |

Any other path is `404`, a wrong method `405`, `OPTIONS` `204`. Pages served from `http://localhost` or `http://127.0.0.1` (the owner setup page) get CORS headers for their own origin; any other origin gets none. A network without its secret answers `503`.

### Requests

| Rule | Limit | Over it |
| --- | --- | --- |
| Content type | `application/json` | `415` |
| Body | 64 KB | `413`, before parsing |
| Batch | 10 calls | `400` with JSON-RPC `-32600` |
| Methods | `getAccountInfo`, `getMultipleAccounts`, `getProgramAccounts`, `getTokenAccountsByOwner`, `getBalance`, `getLatestBlockhash`, `getBlockHeight`, `simulateTransaction`, `sendTransaction`, `getSignatureStatuses`, `getRecentPrioritizationFees`, `getSignaturesForAddress`, `getTransaction` | JSON-RPC `-32601` `method not allowed` |
| `getMultipleAccounts` | 100 keys | JSON-RPC `-32602` |
| `getSignatureStatuses` | 256 signatures | JSON-RPC `-32602` |
| `getRecentPrioritizationFees` | 128 accounts | JSON-RPC `-32602` |
| `getSignaturesForAddress` | one address, `limit` 1 to 50 required | JSON-RPC `-32602` |
| `getTransaction` | one signature | JSON-RPC `-32602` |
| `getProgramAccounts` | programs in `GPA_PROGRAMS`; a program in `GPA_OWNER_PROGRAMS` (`program:offset`, Jupiter Perps at 8) only with `base64`, one owner `memcmp` at that offset and at most one `dataSize` | JSON-RPC `-32602` |
| `sendTransaction`, `simulateTransaction` | base58 or base64 (per `encoding`), at most 1232 bytes decoded | JSON-RPC `-32602` |
| Per IP | 120 calls a minute (each batch call counts) | `429` with `Retry-After` |
| `sendTransaction` per IP | 10 a minute | `429` with `Retry-After` |

Responses carry `cache-control: no-store`. A `getProgramAccounts` result is kept 15 s per network and exact params in memory per isolate; errors are never cached. A request made only of those results carries `cache-control: private, max-age` with the seconds left.

## Modules

### `src/app.js`

Routing, request checks, the getProgramAccounts cache and the upstream call. Upstream ids are replaced by the call's position and the client's ids are put back, so duplicate or null ids in a batch still map to the right answer.

### `src/world.js`, `src/worldtrade.js`

The World proxy: metadata routes, covers, the 5 minute trade count, `/order`, `/send` and the price socket (`src/worldsocket.js`: frame checks both ways and the relay; one upstream connection per app connection, no Durable Object). `worldtrade.js` parses a v0 transaction (signatures, header, static keys, instructions, lookups), verifies the user signature with Web Crypto Ed25519 and reads our CASH fee account.

### `src/ratelimit.js`

Per IP (`cf-connecting-ip`): a counter per isolate plus the Workers rate limit binding. sendTransaction has its own counter per isolate. Over the limit returns `429` with `Retry-After`.

## Configuration

| Name | Kind | Default | Purpose |
| --- | --- | --- | --- |
| `RPC_URL_MAINNET` | secret | none | mainnet provider URL (server only) |
| `RPC_URL_DEVNET` | secret | none | devnet provider URL (server only) |
| `GPA_PROGRAMS` | var | `GV1FMGHRYBjQLaghE5fnGuYCuCcpdt3GD5xEX3TwN16y` | program ids allowed for getProgramAccounts, comma separated; empty allows none |
| `PREDICT_PROGRAM` | var | the pm-AMM program id | served by `/v1/config`; a `_MAINNET` or `_DEVNET` suffix overrides one network |
| `FEE_WALLET` | var | our fee wallet | owner of the USDC account that receives the app fee; same suffix rule |
| `FEE_BPS` | var | `50` | app fee in basis points, 0 to 100; same suffix rule |
| `PERP_PROGRAM` | var | the Velocity program id, set per network (`_DEVNET`, `_MAINNET`) | served by `/v1/perp/config`; perps stay off on a network without it; same suffix rule |
| `BUILDER_WALLET` | var | `FEE_WALLET` | Velocity builder code wallet; same suffix rule |
| `BUILDER_FEE_TENTH_BPS` | var | `50` | builder fee in tenths of a basis point, 0 to 1000 (1%); same suffix rule |
| `DLOB_URL` | var | mainnet: `https://dlob.velocity.exchange` | Velocity DLOB server for `/v1/perp/book`; set per network |
| `PERP_BLOCKED_COUNTRIES` | var | Velocity restricted list | ISO country codes refused perps, comma separated; empty means `US`; same suffix rule |
| `LEND_PROGRAM` | var | the Kamino Lend program id | served by `/v1/lend`; same suffix rule |
| `LEND_MARKETS` | var | devnet: our test market; mainnet: Kamino main market | Kamino LendingMarket addresses, comma separated, at most 8; the first one anchors the market owner and is always listed first; Lend stays off on a network without them; same suffix rule |
| `LEND_LIST_URL` | var | mainnet: `https://api.kamino.finance/v2/kamino-market` | Kamino's public market list; unset turns discovery off (devnet); same suffix rule |
| `LEND_METRICS_URL` | var | mainnet: `https://api.kamino.finance/kamino-market/{market}/reserves/metrics?env=mainnet-beta` | Kamino reserve metrics per market, summed `totalSupplyUsd` sizes a market; at most 4 calls at once and 32 markets; same suffix rule |
| `LEND_MIN_SUPPLY_USD` | var | `20000000` | least supplied USD for a discovered market; same suffix rule |
| `LEND_MARKET_LIMIT` | var | `8` | most markets served, 1 to 8; same suffix rule |
| `LEND_BLOCKED_COUNTRIES` | var | `US,CU,IR,KP,SY,RU,BY` | ISO country codes refused new deposits and borrows, comma separated; empty means `US`; same suffix rule |
| `WORLD_API_KEY` | secret | none | World API key (server only); World routes answer `503` without it |
| `WORLD_PROGRAM`, `WORLD_AUTHORITY`, `WORLD_SETTLEMENT_MINT` | var | World program, market authority, CASH | served in `/v1/config` `world` for the app's on chain market check |
| `WORLD_BLOCKED_COUNTRIES` | var | World's restricted list plus US territories | ISO codes refused every World route |
| `WORLD_BLOCKED_CATEGORIES` | var | `politics` | World categories never served |
| `WORLD_BLOCKED_WORDS` | var | war words | title words that hide an event or market |
| `WORLD_WS_URL` | var | `https://api.world.xyz` | host of World's price socket (`/api/v1/ws`) |
| `WORLD_IMAGE_HOST` | var | `m.world.xyz` | host of World covers |
| `WORLD_ORDER_URL`, `WORLD_LANDER_URL` | var | `https://quote-api.world.xyz`, `https://lander.world.xyz` | World order API and Lander |
| `WORLD_ROUTER`, `WORLD_LANDER_SIGNER` | var | World's router program and Lander signer | the only router `/send` accepts and the required second signer; also served in `/v1/config` for the app checker; `/order` and `/send` answer `503` without them |
| `WORLD_FEE_SCALE` | var | `10` | `platformFeeScale` (k with 3 decimals; fee = k p (1 - p) contracts, so 10 is 0.5% of the trade at 50c and 0.15% at 85c); `0` turns our fee off |
| `WORLD_FEE_ACCOUNT` | var | the CASH (Token 2022) associated account of `FEE_WALLET` | receives our fee; used only once it exists on chain |
| `RATE_LIMIT_PER_MINUTE` | var | `120` | per IP calls a minute in each isolate |
| `SEND_PER_MINUTE` | var | `10` | per IP sendTransaction calls a minute in each isolate |
| `IP_LIMIT` | rate limit binding | 120 per 60 s | per IP limit across isolates |

## Secrets

Locally the provider URLs go in `.dev.vars`; in production they are Cloudflare secrets. Set them from a pipe so the value never reaches the terminal or shell history:

```sh
<command that prints the URL> | tr -d '\n' | npx wrangler secret put RPC_URL_MAINNET
<command that prints the URL> | tr -d '\n' | npx wrangler secret put RPC_URL_DEVNET
```

Never commit `.dev.vars` and never print a provider URL. `/health` reports which networks are configured, never the URL.

## Backup node

Backup nodes: `RPC_URL_MAINNET_2` (Europe), `RPC_URL_MAINNET_3` (Singapore) and `RPC_URL_MAINNET_4` (United States), each optional. History and program scans (`getProgramAccounts`, `getSignaturesForAddress`, `getTransaction`) go to the backup nearest the caller's continent first, then the other backups, then the primary; everything else goes to the primary first, then the backups nearest first. A node that times out or answers 429 or 5xx is skipped for 30 s and the call goes to the other one; a JSON-RPC error is passed through, not retried.
