<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/img/lockup-white.svg">
    <img src=".github/img/lockup-black.svg" alt="0xio" height="72">
  </picture>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-proprietary-black" alt="License proprietary"></a>
  <a href="https://x.com/0xio_x"><img src="https://img.shields.io/badge/X-%400xio__x-000000?logo=x" alt="X"></a>
</p>

# 0xio X

Self-custody iOS app on Solana for trading, predicting, lending and borrowing tokenized stocks, ETH, BTC and SOL. Keys live in an embedded wallet on your phone, 0xio never holds funds, and every transaction is reviewed before it is signed.

- **Version:** 0.1.0
- **Platform:** iOS 17 or later
- **Built with:** SwiftUI, Swift 6 and the Privy Swift SDK
- **License:** [proprietary](LICENSE), all rights reserved
- **Copyright:** (C) 2025-2026 0xio Labs

## Install

- [x.0xio.xyz](https://x.0xio.xyz): access is invite only; join the waitlist there

Tokenized stocks, perps and prediction markets are not offered to US persons or in other restricted regions.

## Development

For 0xio Labs and anyone with written permission; the [license](LICENSE) allows reading only.


Prerequisites: Xcode 26 or later and an Apple Developer team with the app ids `com.oxio.x` and `com.oxio.x.dev`.

Each config in `Config/` has an example file. Copy it without `.example` and fill it in; every filled copy is git ignored. xcconfig reads `//` as a comment, so URLs are written as `https:/$()/host`.

```bash
cp Config/Privy.example.xcconfig Config/Privy.xcconfig      # Privy app id and client id
cp Config/Solana.example.xcconfig Config/Solana.xcconfig    # devnet and mainnet RPC (Debug only)
cp Config/Prices.example.xcconfig Config/Prices.xcconfig    # X_PRICES_URL, the market data Worker
cp Config/Invites.example.xcconfig Config/Invites.xcconfig  # X_INVITES_URL and X_WAITLIST_URL
open "0xio X.xcodeproj"
```

Run the `0xio X` scheme. Debug runs as `com.oxio.x.dev` with a mock engine, so every trade ends on a mock result; Release runs as `com.oxio.x` with no mock code and refuses money actions until the venues are live. Without a Privy config the app signs in with a mock account, without a prices config it shows Prices unavailable, and without an invites config the invite step shows Offline.

## Features

- **Self-custody:** sign in with email, Apple or a passkey through Privy, which creates an embedded Solana wallet on the device. The app signs every transaction itself.
- **Invites:** every account needs a code; each user gets 3 codes, and who invited whom is recorded.
- **Home:** the total with a dot chart, positions by urgency with live mark prices, and market tiles (mood, volatility, breadth, funding, open interest, long to short, liquidations, risk).
- **Trade:** perps on an order book with leverage up to 50x on crypto and 25x on stocks, and spot.
- **Predict:** YES and NO markets on crypto and stock prices, priced by a pm-AMM whose liquidity tightens around 50% and thins towards close.
- **Lend:** isolated markets for tokenized stocks and crypto: deposit, borrow, repay, and collateral chosen per deposit, never against the same asset.
- **Profile:** active positions and predictions, invites, security, notifications and cash.
- **Live Activity:** distance to liquidation on the lock screen and in the Dynamic Island.

## Architecture

```mermaid
flowchart LR
  App[App: SwiftUI screens] --> XKit[XKit: pure logic]
  App --> Privy[Privy: sign in and embedded wallet]
  App --> Live[XLive: Live Activity]
  App --> Invites[Invites Worker]
  App --> Prices[Market data Worker]
  Privy --> Venues[Perp, prediction and lending venues]
```

The app is one SwiftUI target, a local Swift package for the logic and a widget extension. Services only read data and check invites; they never sign.

### App

`App/`, entered at `XApp.swift` and `RootView.swift`. Screens live in `Screens/` (sign in and invites, Home, Trade and Perp, Predict, Lend, Profile and the money sheets), services in `Services/` (sign in, the trade engine, market tiles, alerts and Live Activities) and shared views in `Components/` (dot charts, the dot bar, icons, the island). Every money action opens a review of exactly what gets signed, then slide to confirm, then Face ID.

### XKit

`XKit/`, a local Swift package with no UI: models and formatting, base58, liquidation and health math, lending math, the pm-AMM maths (`PMAMM`), urgency order, review building, alerts, the Solana JSON-RPC client (`SolanaRPC`), the market data client (`PricesClient`) and scoping by network and address.

### XLive

`Live/`, the widget extension (`com.oxio.x.live`). It draws the Live Activity on the lock screen and in the Dynamic Island.

### Config

`Config/`: Info plists, entitlements and the xcconfigs. The URL scheme `oxiox` returns from Privy sign in, `webcredentials:x.0xio.xyz` backs passkeys, and `aps-environment` is there only for the Live Activity push token. Market data reaches the app through our own Worker, so no provider key is ever in the app.

## License

Proprietary, all rights reserved: the code is public to read, not to copy, build or reuse. See [LICENSE](LICENSE). The only runtime package is the [Privy Swift SDK](https://github.com/privy-io/privy-ios), MIT licensed.
