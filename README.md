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
| [`0xio-x-push`](0xio-x-push) | Cloudflare Worker that sends Live Activity pushes for the islands |

## What was built from 1 Dec

- **Widgets and Dynamic Island:** Leverage odds (the chance a 5x, 10x or 20x long or short is liquidated within 24h, or your own position), Solana money flow (net buys across Solana DEX pools, with a spike alert), Crowding (whether a move is led by leverage or spot), Crypto mood (a dot arc meter, small, medium and lock screen) and Stocks mood (breadth plus the average 24h move of the tokenized stocks the price Worker lists, small and medium).
- **Live Activities and push:** island and lock screen views for every feed, the activity attributes and channels, and a push Worker that decides what changed and sends APNs updates. Remote push stays off until the APNs key is set; the islands update while the app runs.
- **Notifications:** pick one island (Off, Leverage odds, Money flow, Crowding, Crypto mood or Stocks mood) from a strip of previews, its options in one row under a live preview; an open position's island takes over while it is open. The red number and red island thresholds (10% and 25%), money flow spikes, crowding flips, and quiet hours on a 24 hour track snapping to 15 minutes.
- **Home edit:** hold a tile, section header or position to edit (like the iPhone home screen); movable Total, Positions and Market sections, tiles that jiggle, reorder, add and remove, and a Risk sort with red positions pinned to the top. Market tiles: Leverage odds, Money flow, Crowding, Crypto mood, Stocks mood, BTC vol 30d, Breadth, Funding, Open interest and Your risk.
- **Tile sheets:** every tile opens a sheet sized to its content with a one line definition, the live value in a sentence, a scale with both ends named, its switches and every input it is computed from.
- **Prices Worker feeds:** `/v1/odds`, `/v1/flow`, `/v1/crowding`, `/v1/mood` and `/v1/pulse`.
- **Background refresh:** while the app is closed, iOS wakes it about every 15 min or later to refresh the widgets and islands and send new market alerts, never the same one twice.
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
- **Trading:** Predict trades on Solana through the pm-AMM program, read and sent through our keyless RPC Worker. Perp and Lend run on test data in this build, marked with a Test tag.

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

xcconfig reads `//` as a comment, so write URLs as `https:/$()/host`. Run the `0xio X` scheme (Debug, mock engine) or `0xio X Beta` (optimised like Release, with the mock engine and live data). Without a Privy config the app signs in with a mock account.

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

`0xio-x-app/App`, entered at `XApp.swift` and `RootView.swift`. Screens live in `Screens/` (sign in and invites, Home, Trade and Perp, Predict, Lend, Profile and the money sheets), services in `Services/` (sign in, the trade engine, signals, islands, push and alerts) and shared views in `Components/`. Every money action opens a review of exactly what gets signed, then slide to confirm, then Face ID.

### XKit

`0xio-x-app/XKit`, a local Swift package with no UI: models and formatting, liquidation, odds and lending math, the pm-AMM maths, review building, alerts, the signal decoders, the market data client and scoping by network and address.

### XLive

`0xio-x-app/Live`, the widget extension: the Leverage odds, Money flow, Crowding and Crypto mood widgets, and the Live Activities on the lock screen and in the Dynamic Island.

### Config

`0xio-x-app/Config`: Info plists, entitlements and the xcconfig examples. Market data reaches the app through the prices Worker, so no provider key is ever in the app.

### Workers

Each Worker folder has its own README: [prices](0xio-x-prices), [invites](0xio-x-invites) and [push](0xio-x-push).

## License

Proprietary, all rights reserved: the code is public to read; hackathon judges may build and run it to evaluate the submission. See [LICENSE](LICENSE). The only runtime package in the app is the [Privy Swift SDK](https://github.com/privy-io/privy-ios), MIT licensed.
