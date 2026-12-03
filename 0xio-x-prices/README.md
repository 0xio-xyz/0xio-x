# 0xio X prices

A Cloudflare Worker that serves market data to the 0xio X iOS app and its widgets: spot prices, chart history, market tiles, the island feeds (`/v1/odds`, `/v1/flow`, `/v1/crowding`, `/v1/mood`, `/v1/pulse`), token variants, risk grades and token icons. With `MARKET_SOURCE=coingecko` (the default) prices and charts come from CoinGecko; the island feeds always do. The Tokens API supplies token variants, risk grades and icons. Everything is cached at the edge, and the app never holds a key.

Bindings: a KV namespace bound as `LAST_GOOD` and a rate limit binding `IP_LIMIT`.

## Install

Node 22 or later and a Cloudflare account with Workers.

```sh
npm install
npx wrangler dev
```

Secrets: `CG_PRO_API_KEY`, optional `CG_DEMO_API_KEY` and `TOKENS_API_KEY`, in `.dev.vars` locally.

The only package is `wrangler`, as a dev dependency. The Worker has no runtime dependencies.

## Contribution

1. Run locally with `npx wrangler dev` and the keys in `.dev.vars`.
2. After changing the asset map, open `/v1/variants/:symbol` for each stock to see the picked mint.
3. Deploy with `npm run deploy`.
4. Open `/health`, `/v1/prices`, `/v1/chart/BTC?range=1d`, `/v1/market`, `/v1/odds`, `/v1/flow`, `/v1/crowding`, `/v1/mood` and `/v1/pulse` on the deployed URL and compare prices with CoinGecko.

## Architecture

```mermaid
flowchart LR
  App[0xio X app and widgets] -->|GET| W[Worker]
  Push[Push Worker] -->|service binding| W
  W --> RL[Per IP limit]
  W --> M[Memory and Cache API]
  M -->|miss| CG[CoinGecko Pro, then public]
  M -->|variants, risk, icons| Tok[Tokens API]
  M -->|all upstreams down| KV[KV last good]
  W --> L[Logo bytes: memory, KV]
  L -->|allow listed URL from Tokens| Img[Tokens logo storage]
```

Every read goes through one cache entry per key. A fresh entry is served as is. A miss calls CoinGecko once even when many requests arrive together. The response is validated before it is cached; an invalid or failed response is never cached and never passed through. If the upstream fails, the last good value is served with `stale: true`. With no last good value the client gets `503 {"error":"unavailable"}`.

## Endpoints

All are `GET`, JSON and CORS open (`*`).

| Path | Returns | Fresh for |
| --- | --- | --- |
| `/v1/prices` | price, 24h change in percent, 24h volume, mint, variant, source and `logo` per symbol from CoinGecko `/simple/price`, plus `missing` | 15 s |
| `/v1/chart/:symbol?range=1d\|1w\|1m\|1y` | `points` as `[ms, close]` and `volumes`, at most 200, from CoinGecko `/coins/{id}/market_chart` (`candles: null`, rolling 24h volumes); with `MARKET_SOURCE` unset, Tokens candles `[ms, open, high, low, close, volume]` (15m, 1H, 4H, 1D) go first | 5, 10, 15, 15 min |
| `/v1/variants/:symbol` | every issuer variant with label, redeemability tier, liquidity, price, advisory, mint, logo and which one is picked | 30 min |
| `/v1/risk/:symbol` | grade, score, label, tone, caps and advisory for the picked mint; `grade` is null when unscored | 10 min |
| `/v1/logo/:mint` | the icon bytes (png, webp or jpeg, at most 256 KB) for a mint of a listed asset, else 404 | 1 day |
| `/v1/logo/asset/:symbol` | the asset artwork for a listed symbol | 1 day |
| `/v1/market` | BTC dominance, BTC 30 day realized volatility with the 30 day low, high and last daily close, perps funding and open interest for BTC, ETH and SOL | 60 s (volatility 10 min) |
| `/v1/pulse` | Widget feed: global market cap and 24h change, fear and greed (CoinGecko), trending Solana pools, top movers and tokenized stock moves; `missing` names any part that could not load | 60 s |
| `/v1/odds` | per BTC, ETH and SOL: price, daily sigma and 30 day annualized volatility, funding (OI weighted) and the 24h liquidation touch odds for 5x, 10x and 20x long and short; `leverage=2,50` picks other leverages (2 to 50, up to 8); with `asset`, `side`, `liq` (and optional `notional`) also `position` | price 30 s, funding 3 min, OHLC 1 h |
| `/v1/flow` | Solana money flow: top tokens by 1h net buy (`inflows`), biggest `outflows`, xStocks (`stocks`) and `spikes` (`spike_usd` 25000, 50000, 100000 or 250000, default 50000), with buy, sell and net USD for m5, m15, h1, h6 and h24 | 60 s (pool list 10 min, xStock pools 30 min, xStock mints 1 day) |
| `/v1/crowding` | per BTC, ETH and SOL: leverage score 0 to 100, `read` (`leverage_long`, `leverage_short` or `spot`), funding, open interest and its 1h and 24h change | 3 min |
| `/v1/mood` | CoinGecko fear and greed: `current` value and sentiment from `/global`, and `days` (30 daily points from `/global/fear_and_greed_chart`) for the Home mood tile | 5 min (30 days 1 h) |
| `/health` | status, upstream in use (`pro`, `free` or `cache`), key expiry, cache ages | never cached |

Every payload carries `as_of`, `stale` and `source` (`tokens`, `coingecko-pro`, `coingecko-free` or `cache`), and every price row carries its own `source`. Each market field carries its own `source`, `endpoint`, `as_of` and `stale`.

## Modules

### `src/assets.js`

The symbol map the app uses: the Tokens asset id, the CoinGecko ID used as fallback, and how the traded mint is picked. Mints are never written in the code; they are read from Tokens `/variants` and picked at runtime.

| Symbol | Tokens asset | CoinGecko ID | Pick |
| --- | --- | --- | --- |
| BTC | `bitcoin` | `bitcoin` | most liquid variant |
| ETH | `ethereum` | `ethereum` | most liquid variant |
| SOL | `solana` | `solana` | most liquid variant, yield tokens excluded |
| AAPL | `apple` | `apple-xstock` | xStock |
| NVDA | `nvidia` | `nvidia-xstock` | xStock |
| TSLA | `tesla` | `tesla-xstock` | xStock |
| SPY | `sp500` | `sp500-xstock` | xStock |
| USDC | `usd` | `usd-coin` | symbol USDC |
| USDT | `usd` | `tether` | symbol USDT |

Variants flagged `compromised` or `blocked` are never picked. `ASSET_IDS` replaces the map without a code change (validated JSON); a `mint` there pins the variant. A symbol no source returns is omitted and listed under `missing`; no price is ever invented.

### `src/sources/tokens.js`

The Tokens API client (`x-api-key`). 429, 5xx and network errors retry up to 3 times with exponential backoff and jitter (250 ms, 500 ms, 1 s plus up to 150 ms); 400, 401, 403 and 404 never retry, and 401 or 403 pauses Tokens for 10 minutes. Fan-out is capped at 3 parallel calls. `/health` shows the last status, the last 429 and the current 429 streak.

### `src/sources/upstream.js`

Calls CoinGecko Pro with `x-cg-pro-api-key` while the key is set and not past `CG_PRO_KEY_EXPIRES` (end of that day, UTC). A 401 or 403 pauses Pro for 10 minutes. Any Pro failure falls back to the public API, which sends `x-cg-demo-api-key` when `CG_DEMO_API_KEY` is set. Logs carry tier, status and path only.

### `src/parse.js`

Validates and shapes upstream data. Tokens snapshots count only with `hasMarket`; a snapshot older than 10 minutes yields to CoinGecko and is kept only when CoinGecko fails. Risk reads a grade only when the mint was scored. CoinGecko: positive finite prices, ordered chart points, dominance between 0 and 100. Charts are downsampled to 200 points keeping both ends. Volatility is the sample standard deviation of 30 daily log returns, annualized with 365 days, the same formula the app uses. Perps funding is the open interest weighted mean of the latest rate per venue, in percent per funding interval as each venue reports it; venues not traded in the last hour, with no open interest or with a rate above 5 percent are skipped.

### `src/feeds/odds.js`

Liquidation odds for the Leverage odds widget and island. Pure functions, kept byte for byte identical with the push Worker's copy so both compute the same numbers.

- Liquidation price: `entry x (1 - 1/leverage + mm)` for a long, `entry x (1 + 1/leverage - mm)` for a short, maintenance margin `mm` = 0.5 percent. The market table opens each position at the current price.
- Daily sigma: hourly candles from `/coins/{id}/ohlc/range` over 30 days, the last close of each 4h bucket, the sample standard deviation of 4h log returns (gaps skipped) times the square root of 6. Falls back to `/coins/{id}/ohlc?days=30`, which is 4h already.
- Odds of touching within 24h: `2 x N(-distance)` with `distance = |ln(price / barrier)| / sigma` (driftless lognormal, reflection rule). A crossed barrier is 1.
- Funding: the barrier moves by `price x funding per 8h x 3` over the day, so the side that pays funding gets closer to liquidation and the side that receives it gets further away. Funding is per 8h as CoinGecko reports it.
- Levels: `lo` under 10 percent (black island), `md` from 10 percent (red number), `hi` from 25 percent (red island).

Funding and open interest come from `/derivatives/underlyings` (aggregated per asset), with the per venue `/derivatives` tickers, open interest weighted, as fallback. The price is `/simple/price`, then the underlyings price.

### `src/feeds/flow.js`

Solana money flow. The pool set is the top 60 Solana pools by 24h volume plus the top 2 pools of each xStock (mints read from `/coins/{id}` platforms, never written in the code); their buy and sell USD come from `/onchain/networks/solana/pools/multi` with `include_volume_breakdown=true`. Pools are merged per base token; stablecoins and pools under 100,000 USD of reserve are skipped (xStocks are always kept). A spike is a 15 minute net flow of at least 50,000 USD that is at least half of the 1h net flow, in either direction.

### `src/feeds/crowding.js`

Crowding. Score = `50 x min(1, OI change 24h / 10%) + 50 x min(1, |funding per 8h| / 0.03%)`. From 50 the move is `leverage_long` when the price is up over 24h and `leverage_short` when it is down; under 50 it is `spot`. The 24h OI change is CoinGecko's own; the Worker also keeps an OI snapshot every hour in KV (`crowding:oi:<symbol>`, 26 hours) and uses it when CoinGecko omits the change.

### `src/edge/cache.js`

Memory per isolate, then the Cache API (only with `CACHE_API=on`), then KV for the last good value. A last good value is written only when it changed and the stored copy is older than `LAST_GOOD_EVERY_MIN` (240); the age is read from KV, so a new isolate does not write again. The Cache API has no effect on `workers.dev` and still costs a subrequest, so it stays off until the Worker has a custom domain.

### `src/sources/logo.js`

Fetches an icon only from a URL the Tokens API returned for a listed asset, and only on `storage.googleapis.com/tokens-asset-logos-prd/` or `api.tokens.xyz/logos/`. It accepts png, webp and jpeg up to 256 KB (never SVG), keeps 64 icons in memory and the bytes in KV for 7 days, and remembers a miss for 10 minutes so a missing icon returns 404 fast. The app never contacts the logo hosts.

### `src/edge/ratelimit.js`

120 requests a minute per IP (`cf-connecting-ip`): a counter per isolate plus the Workers rate limit binding. Over the limit returns `429` with `Retry-After`.

## Free plan

The Worker fits the Workers Free plan.

| Limit (Free) | Use |
| --- | --- |
| 1,000 KV writes a day | about 79 cache keys at most 6 last good writes a day each (474), OI snapshots 3 an hour (72), logos a few a week: about 550 at most |
| 50 subrequests a request (fetch, KV) | a cold `/v1/odds` makes at most 18 CoinGecko calls (Pro then public for each) and 10 KV calls; a cold `/v1/flow` at most 20 and 8 |
| 10 ms CPU a request | the heaviest refresh, `/v1/flow`, parses about 220 KB of pool JSON: about 2 ms in Node |
| 100,000 requests a day | the push Worker's cron adds 2 a minute (2,880 a day) on top of app traffic |

On Workers Paid: set `LAST_GOOD_EVERY_MIN` to 10 for fresher fallbacks, turn on `CACHE_API` once there is a custom domain, and the subrequest and CPU headroom is no longer a concern.

## Configuration

| Name | Kind | Default | Purpose |
| --- | --- | --- | --- |
| `TOKENS_API_KEY` | secret | none | Tokens API key (server only) |
| `CG_PRO_API_KEY` | secret | none | CoinGecko Pro key |
| `CG_DEMO_API_KEY` | secret | none | CoinGecko Demo key for the public fallback |
| `CG_PRO_KEY_EXPIRES` | var | `2026-12-31` | last day the Pro key is used |
| `RATE_LIMIT_PER_MINUTE` | var | `120` | per IP counter in each isolate |
| `LAST_GOOD_EVERY_MIN` | var | `240` | least minutes between KV last good writes per key |
| `MARKET_SOURCE` | var | `coingecko` | `coingecko` keeps prices and charts on CoinGecko; unset lets tokens.xyz snapshots and candles go first |
| `CACHE_API` | var | off | `on` to use the Cache API (custom domain only) |
| `ASSET_IDS` | var | built in map | JSON symbol map, `{"SYM":{"asset":"tokens-id","cg":"coingecko-id","kind":"crypto\|stock\|stable","mint":"optional pin","symbol":"optional variant symbol"}}` |
| `LAST_GOOD` | KV binding | | last good values and logo bytes |
| `IP_LIMIT` | rate limit binding | 120 per 60 s | per IP limit across isolates |

## Secrets

Locally the keys go in `.dev.vars`; in production they are Cloudflare secrets. Set them from a pipe so the value never reaches the terminal or shell history:

```sh
<command that prints the key> | tr -d '\n' | npx wrangler secret put TOKENS_API_KEY
<command that prints the key> | tr -d '\n' | npx wrangler secret put CG_PRO_API_KEY
```

Never commit `.dev.vars`, never print a key and never put one in a URL. `/health` reports whether a key is configured and when it expires, never the key.

The CoinGecko Pro key expires on 31 December 2026. After that every CoinGecko call uses the public API, then the last good values, without a deploy. CoinGecko refuses keyless calls from Cloudflare Workers (403), so set `CG_DEMO_API_KEY` (free Demo plan) to keep the fallback live.
