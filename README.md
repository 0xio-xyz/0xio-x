<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/img/lockup-white.svg">
    <img src=".github/img/lockup-black.svg" alt="0xio X" height="64">
  </picture>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-proprietary-black" alt="License proprietary"></a>
  <a href="https://x.com/0xio_x"><img src="https://img.shields.io/badge/X-%400xio__x-000000?logo=x" alt="X"></a>
</p>

# 0xio X

Self-custody iOS app on Solana for trading, predicting, lending and borrowing tokenized stocks, ETH, BTC and SOL, with home screen widgets and Dynamic Island alerts fed by CoinGecko. Keys live in an embedded wallet on the phone, 0xio never holds funds, and every transaction is reviewed before it is signed.

- **Version:** 0.1.0
- **Platform:** iOS 17 or later
- **Built with:** SwiftUI, Swift 6, WidgetKit, ActivityKit, the Privy Swift SDK and Cloudflare Workers
- **License:** [proprietary](LICENSE); hackathon judges may build and run it
- **Copyright:** (C) 2025-2026 0xio Labs

<p align="center">
  <img src=".github/img/home.png" alt="Home" width="240">
  <img src=".github/img/predict.png" alt="Predict" width="240">
  <img src=".github/img/live.png" alt="Live liquidation alert on the lock screen and in the Dynamic Island" width="240">
</p>

## Install

- TestFlight: https://testflight.apple.com/join/BccenuhQ
- [x.0xio.xyz](https://x.0xio.xyz): access is invite only; join the waitlist there

Tokenized stocks, perps and prediction markets are not offered to US persons or in other restricted regions.

## Repository layout

| Folder | What it is |
| --- | --- |
| [`0xio-x-app`](0xio-x-app) | The iOS app: Xcode project, SwiftUI app, the XKit logic package, the widget extension and config |
| [`0xio-x-prices`](0xio-x-prices) | Cloudflare Worker that turns CoinGecko data into the feeds the app and widgets read |
| [`0xio-x-invites`](0xio-x-invites) | Cloudflare Worker for invite codes and who invited whom |
| [`0xio-x-push`](0xio-x-push) | Cloudflare Worker that sends Live Activity pushes for the islands and lend, perps and Predict alerts |

## What was built from 1 Dec

- **Widgets and Dynamic Island:** Leverage odds (the chance a 5x, 10x or 20x long or short is liquidated within 24h, or your own position), Solana money flow (net buys across Solana DEX pools, with a spike alert), Crowding (whether a move is led by leverage or spot), Crypto mood (a dot arc meter, small, medium and lock screen) and Stocks mood (breadth plus the average 24h move of the tokenized stocks the price Worker lists, small and medium).
- **Live Activities and push:** island and lock screen views for every feed, the activity attributes and channels, and a push Worker that decides what changed and sends APNs updates. Remote push stays off until the APNs key is set; the islands update while the app runs.
- **Notifications:** pick one island (Off, Leverage odds, Money flow, Crowding, Crypto mood or Stocks mood) from a strip of previews, its options in one row under a live preview; an open position's island takes over while it is open. The red number and red island thresholds (10% and 25%), money flow spikes, crowding flips, and quiet hours on a 24 hour track snapping to 15 minutes.
- **Home edit:** hold a tile, section header or position to edit (like the iPhone home screen); movable Total, Positions and Market sections, tiles that jiggle, reorder, add and remove, and a Risk sort with red positions pinned to the top. Market tiles: Leverage odds, Money flow, Crowding, Crypto mood, Stocks mood, BTC vol 30d, Breadth, Funding, Open interest and Your risk.
- **Tile sheets:** every tile opens a sheet sized to its content with a one line definition, the live value in a sentence, a scale with both ends named, its switches and every input it is computed from.
- **Prices Worker feeds:** `/v1/odds`, `/v1/flow`, `/v1/crowding`, `/v1/mood` and `/v1/pulse`.
- **Background refresh:** while the app is closed, iOS wakes it about every 15 min or later to refresh the widgets and islands and send new market alerts, never the same one twice.
- **Lend, Perps and Predict live surfaces:** home and lock screen widgets, Live Activities and island for lend health and confirmations, perp positions and Jupiter keeper requests, and Predict countdowns and results, with alerts at levels set per area in Notifications.
- **Invites by address:** inviters and joiners show as a short wallet address, never a name or picture.

## How CoinGecko API is used

Every call is made by `0xio-x-prices`; the app never holds a key. With `MARKET_SOURCE=coingecko` (the default) prices and charts stay on CoinGecko.

| CoinGecko endpoint | Worker route | What the user sees |
| --- | --- | --- |
| `/simple/price` | `/v1/prices`, `/v1/odds` | Live prices on Trade, Home, Lend, Predict cards and the widgets, Breadth and Stocks mood |
| `/coins/{id}/market_chart` | `/v1/chart`, `/v1/market` | Price charts (1D to 1Y), the BTC 30 day volatility tile and its 30 day low, high and last close |
| `/coins/{id}/ohlc/range` (hourly, 30 days) | `/v1/odds` | Daily volatility behind the Leverage odds island, widget and tile |
| `/derivatives/underlyings` (falls back to `/derivatives`) | `/v1/odds`, `/v1/crowding`, `/v1/market` | Funding and open interest in the odds, the Crowding widget and island, and the funding and open interest tiles |
| `/global` | `/v1/market`, `/v1/mood`, `/v1/pulse` | BTC dominance, today's Crypto mood and the global market cap |
| `/global/fear_and_greed_chart` | `/v1/mood` | The 30 day mood history (yesterday and 7 days ago) on the mood widget and tile |
| `/onchain/networks/solana/pools`, `/onchain/networks/solana/tokens/multi` and `/onchain/networks/solana/pools/multi` with volume breakdown | `/v1/flow` | Solana money flow: top tokens by 1h net buy, outflows, xStocks and spikes |
| `/onchain/networks/solana/trending_pools` | `/v1/pulse` | Trending Solana pools for the widget feed |
| `/coins/{id}` | `/v1/flow` | The Solana mints of tokenized stocks, read instead of written in code |

## How Solana is used

- **Wallet:** sign in with email, Apple or a passkey through Privy creates an embedded Solana wallet on the device. The app signs every transaction itself, and every cache and setting is scoped to the network and that address.
- **On-chain data:** Money flow reads Solana DEX pools through the CoinGecko onchain API, so the widget and island show real buys and sells.
- **Trading:** Predict trades on Solana through the pm-AMM program, read and sent through our keyless RPC Worker: buy, sell, switch sides, redeem a pair and claim, with markets grouped by category from their names. BTC, ETH and SOL perps trade on Velocity (collateral in USDT) through the same Worker, and on Jupiter Perps (USDC, keeper filled, up to 20x) for wallets Velocity cannot open. Lend deposits, withdraws, borrows and repays on Kamino Lend. Stock perps have no venue yet. Practice data only runs in the simulator with `-XMockData`.

## Setup

### App

Xcode 26 or later and an Apple Developer team.

```sh
cd 0xio-x-app
cp Config/Privy.example.xcconfig Config/Privy.xcconfig      # Privy app id and client id
cp Config/Prices.example.xcconfig Config/Prices.xcconfig    # X_PRICES_URL, the prices Worker
cp Config/Invites.example.xcconfig Config/Invites.xcconfig  # X_INVITES_URL and X_WAITLIST_URL
cp Config/Solana.example.xcconfig Config/Solana.xcconfig    # devnet and mainnet RPC, Debug only
cp Config/Push.example.xcconfig Config/Push.xcconfig        # X_PUSH_URL, optional
open "0xio X.xcodeproj"
```

xcconfig reads `//` as a comment, so write URLs as `https:/$()/host`. Run the `0xio X` scheme (Debug) or `0xio X Beta` (optimised like Release, live data only). Mock data and a mock account exist only in a Debug simulator: pass `-XMockData` (and `-XMockAuth` to skip Privy). Release and Beta never fall back to mock data; without a Privy config sign in is unavailable.

### Workers

Node 22 or later and a Cloudflare account. In each Worker folder:

```sh
npm install
npx wrangler dev
```

Each Worker README names the secrets it needs. Put them in a `.dev.vars` file locally and in Cloudflare secrets in production.

The [license](LICENSE) lets hackathon judges build and run the app and the Workers, unmodified except for their own configuration, to evaluate the submission.

## Architecture

```mermaid
flowchart LR
  App[App: SwiftUI screens] --> XKit[XKit: pure logic]
  App --> Privy[Privy: sign in and embedded Solana wallet]
  App --> Live[XLive: widgets and Live Activities]
  App --> Prices[Prices Worker]
  App --> Invites[Invites Worker]
  App --> Push[Push Worker]
  Live --> Prices
  Prices --> CG[CoinGecko API]
  Push --> Prices
  Push --> APNs[APNs]
```

The app is one SwiftUI target, a local Swift package for the logic and a widget extension. The Workers only read data, check invites and send pushes; they never sign.

### App

`0xio-x-app/App`, entered at `XApp.swift` and `RootView.swift`. Screens live in `Screens/` (sign in and invites, Home, Trade and Perp, Predict, Lend, Profile and the money sheets), services in `Services/` (sign in, the trade engine, signals, islands, push and alerts) and shared views in `Components/`. Every money action opens a review of exactly what gets signed, then slide to confirm, then Face ID. App lock (Profile, Security) asks for Face ID, Touch ID or the passcode at launch and after 30 seconds in the background. Alerts: Funding fires when the prices Worker's 8 hour funding turns against a held BTC, ETH or SOL perp; Money in reads transfers into the wallet (SOL) and its USDC account that someone else signed; Price alerts take an above and below level per asset and re-arm after a 0.5% move back. These three run while the app is open or refreshing in the background. The push Worker gets the lend holdings with their reserve, Predict and World holdings with the Predict push to start token and the running countdowns, every Jupiter take profit and stop loss request (removed before the app cancels, replaces or closes it), the Velocity account with order ids about to be cancelled, and keeper requests with their direction.

### XKit

`0xio-x-app/XKit`, a local Swift package with no UI: models and formatting, liquidation, odds and lending math, the pm-AMM maths, review building, alerts, the signal decoders, the market data client and scoping by network and address.

### Perps on Velocity

`XKit/Sources/XKit/Perp` reads the Velocity program (`vELoC1audYbSYVRXn1vPaV8Axoa9oU6BYmNGZZBDZ1P`, the same id on devnet and mainnet) without its SDK: State, perp and spot markets, Pyth Lazer oracles, the zero-copy User account and the builder escrow, all found by PDA and market index; oracles and the quote mint are read from the market accounts. It builds place and take market orders (filled against the AMM in the same transaction, full fill or nothing, the limit as the max slippage price), reduce-only closes, deposits and withdrawals, and sets up the account and the builder approval in the first trade. Margin, PnL, funding and liquidation price follow the program and match the Velocity SDK to the micro USDT on shared vectors. The app (`App/Services/Perp`, `App/Screens/Perp`) shows Velocity markets without the Test tag; stock perps have no venue and keep it. The program id is pinned in code; the builder wallet, the builder fee and the region gate come from the Worker's `/v1/perp/config`, and perps on a network stay off until the Worker serves its config.

### Perps on Jupiter

`XKit/Sources/XKit/Perp/Jupiter*` builds Jupiter Perps keeper requests from the program's IDL: open, decrease or close, take profit and stop loss, and cancel, with fees, borrow, liquidation and PnL matching Jupiter's own figures. The app uses it on mainnet when the wallet has no Velocity account and Velocity is not taking new ones, and follows each request until the keeper fills or rejects it.

### Order edits and swap

Open Velocity limit, take profit and stop loss orders are edited in place with the program's `modify_order`; Jupiter TP and SL requests are updated in place with `update_decrease_position_request2`, or cancelled and replaced in one transaction when the size changes. Every edit shows the old and new values before signing.

`XKit/Sources/XKit/Swap` runs spot through the Jupiter swap API (base URL `X_SWAP_URL` in `Config/X.xcconfig`): a quote, then a legacy swap transaction that is decoded and checked against the quote (fee payer, programs, token accounts, mints, amounts, slippage, no platform fee) to build the review. Mints are verified on chain. The app signs with Privy, sends through the RPC Worker and waits for confirmation. There is no 0xio swap fee yet.

### World markets

`XKit/Sources/XKit/World` reads World prediction markets (Solana, docs.world.xyz) through the rpc Worker's `/v1/world/*`: event, market, order book, YES history and position decoders, the category board, the chain config from `/v1/config` (program, authority, CASH mint, region) with a last good copy, and `WorldMarketAccount.verify`, which checks a market account's owner, authority, settlement mint, mints and PDA before any trade path may use it. Predict lists World first on mainnet. Live YES prices come over the rpc Worker's `/v1/world/ws` socket (World's `world_prices` channel; the key stays in the Worker) while Home or a market page shows a market; polling the order book stays as the fallback.

Trading (`World/WorldTrade.swift`, `App/Services/Predict/WorldTrading.swift`, `App/Screens/Predict/WorldTradeSheet.swift`): Buy YES and Buy NO pay CASH or USDC (World adds the swap leg), Sell closes a position for CASH before resolution. The amount quotes through the Worker's `/v1/world/order` 250 ms after the last key press. The review is built only after: the market account is verified on chain, the v0 transaction is decoded with its address lookup tables (fetched through our RPC, owner and active state checked), and `WorldTrade.review` proves the fee payer is the wallet, the signers are the wallet and Lander, the slots are empty, only compute budget, World's router and the wallet's own associated token accounts are used, the market ledger, mints and the wallet's input and output accounts match the market and side, and the router's amount, quoted output, slippage and fee scale match the order (our fee only with our fee account from `/v1/config`). A simulation must then move exactly the paid amount out and at least the minimum in. The review shows you pay, shares you get, average price, minimum, 0xio fee, network fee, market and side; after the slide and Face ID, Privy signs, the signed bytes must keep the message and Lander's empty slot, the scope is asserted, and the Worker's `/v1/world/send` hands it to Lander. Confirmation polls our RPC until the order's last valid block height; an unclear outcome shows Not confirmed and never offers a resend. Winnings redeem automatically on World; Profile shows Redeeming, then Redeemed rows from World activity. World positions and CASH count in the Home and Profile totals.

### Home

Sections (movable on long press): Total, Positions, Lend, Happening and Market. Lend (HL1) shows one row per borrow and deposit with amount, APY and value, the account health under the borrows and a live earned today counter; it is hidden without a lend position and keeps its row count per network and address while loading. Happening (HP3) shows the World market with the most trades in the last 5 minutes (it changes only after another market leads 3 ticks in a row) and the 3 markets closing soonest with second countdowns; it is hidden on devnet and where World is region blocked. The Total chart's 1W, 1M, 1Y and All ranges draw from portfolio snapshots the app records on the device (at most hourly, per network and address, older than 35 days kept daily, 2000 points at most); a range shows only once it has enough real points.

### Lend on Kamino

`XKit/Sources/XKit/Lend` reads Kamino Lend (`KLend2g3cP87fffoy8q1mQqGKjrxjC8boSyAYavgmjD`, the same id on devnet and mainnet) without its SDK: LendingMarket, Reserve and Obligation decoders, the market authority, user metadata, obligation, referrer and farm PDAs, Pyth and Scope prices, and the rent sysvar. It builds deposit, withdraw, borrow and repay as one legacy transaction each: compute budget, the token account (SOL wrapped and unwrapped in the same transaction), user metadata and obligation on first use, the farm account where a reserve has a farm, refresh of every reserve in the obligation, refresh obligation, then the v2 action. Instruction bytes and accounts match the klend SDK on shared vectors, and position, borrow limit and health follow the program (deposits times LTV and liquidation threshold, debt times borrow factor). The app (`App/Services/Lend`, `App/Screens/Lend`) shows the chain markets without the Test tag. The Lend tab leads with the best rate right now (highest Earn APY among active markets with deposit room and at least $100k supplied, `LendBrowse.bestMinSuppliedUSD`) and a live counter of what $1,000 there earns today (since 00:00 UTC), then SOL and USDC, then every other market in list order; tapping a market opens its sheet with Supply and Borrow. The program id is pinned in code; markets, reserves, the referrer and the region gate come from the Worker's `/v1/lend`, last good copy per network. Kamino counts every deposit as collateral for every borrow, so the app keeps one asset from backing its own borrow by refusing to borrow an asset you have deposited or deposit one you owe. Where the region is blocked only Withdraw and Repay stay open.

### XLive

`0xio-x-app/Live`, the widget extension: the Leverage odds, Money flow, Crowding, Crypto mood, Lend, Positions and Predict widgets, and the Live Activities on the lock screen and in the Dynamic Island.

### Config

`0xio-x-app/Config`: Info plists, entitlements and the xcconfig examples. Market data reaches the app through the prices Worker, so no provider key is ever in the app.

### Workers

Each Worker folder has its own README: [prices](0xio-x-prices), [invites](0xio-x-invites) and [push](0xio-x-push).

## License

Proprietary, all rights reserved: the code is public to read; hackathon judges may build and run it to evaluate the submission. See [LICENSE](LICENSE). The only runtime package in the app is the [Privy Swift SDK](https://github.com/privy-io/privy-ios), MIT licensed.
