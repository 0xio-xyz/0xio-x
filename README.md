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

0xio X is a self-custody financial application for iOS. Users can trade tokenized stocks and crypto assets, trade perpetual contracts, use prediction markets, lend assets, and borrow assets.

0xio X is a standalone application developed by 0XIO LABS PTE. LTD., operating independently from and outside the existing 0xio ecosystem.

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

Tokenized stocks, perps and prediction markets are not offered to US persons or in other restricted regions.

## Repository layout

| Folder | What it is |
| --- | --- |
| [`0xio-x-app`](0xio-x-app) | The iOS app: Xcode project, SwiftUI app, the XKit logic package, the widget extension and config |
| [`0xio-x-prices`](0xio-x-prices) | Cloudflare Worker that turns CoinGecko data into the feeds the app and widgets read |
| [`0xio-x-invites`](0xio-x-invites) | Cloudflare Worker for invite codes and who invited whom |
| [`0xio-x-push`](0xio-x-push) | Cloudflare Worker that sends Live Activity pushes for the islands and lend, perps and Predict alerts |

## Features added from 1 December

- **Widgets and Dynamic Island:** The application provides the following market data views:
  - **Leverage odds:** Shows the estimated chance that a 5x, 10x, or 20x long or short position will be liquidated within 24 hours. It can also show the risk for the user's own position.
  - **DEX money flow:** Shows net buys across decentralized exchange pools and sends an alert when trading activity increases sharply.
  - **Crowding:** Shows whether market activity is mainly driven by leveraged positions or spot trades.
  - **Crypto mood:** Shows crypto market sentiment in a dot-arc meter. The widget has small, medium, and Lock Screen sizes.
  - **Stocks mood:** Shows market breadth and the average 24-hour price change for the tokenized stocks listed by the Prices Worker. The widget has small and medium sizes.
- **Live Activities and push updates:** The application provides Live Activity views on the Lock Screen and in the Dynamic Island for each feed. The push Worker checks for changes and sends updates through Apple Push Notification service (APNs). Remote push updates remain disabled until the APNs key is configured. Live Activities can update while the application is running.
- **Notifications:** Users can select one Dynamic Island feed: Off, Leverage odds, Money flow, Crowding, Crypto mood, or Stocks mood. The application shows a live preview and the settings for the selected feed. An open position can replace the selected feed while that position is open. Users can set the red-number and red-island thresholds to 10% or 25%. They can also set alerts for money-flow spikes and changes in crowding. Quiet hours use a 24-hour control with 15-minute steps.
- **Home screen editing:** Users can press and hold a tile, section heading, or position to edit it. Users can move the Total, Positions, and Market sections. They can add, remove, and reorder tiles. During editing, tiles move to show that they can be changed. The Risk sort places positions with red risk status at the top. Market tiles include Leverage odds, Money flow, Crowding, Crypto mood, Stocks mood, BTC 30-day volatility, Breadth, Funding, Open interest, and Your risk.
- **Tile details:** Each tile opens a detail sheet. The sheet shows a short definition, the current value, a scale with labels at both ends, the available switches, and the inputs used to calculate the value.
- **Prices Worker feeds:** The Worker provides `/v1/odds`, `/v1/flow`, `/v1/crowding`, `/v1/mood`, and `/v1/pulse`.
- **Background refresh:** When the application is closed, iOS can start it in the background about every 15 minutes or later. The application uses this time to update widgets and Live Activities and to send new market alerts. It does not send the same alert more than once.
- **Lend, Perps, and Predict views:** The application provides Home and Lock Screen widgets, Live Activities, and Dynamic Island views for lending health and confirmations, perpetual positions and Jupiter keeper requests, and prediction market countdowns and results. Users set alert levels for each area in Notifications.
- **Invites:** The application displays a short wallet address for each inviter and invited user. It does not display a name or profile picture.

## CoinGecko API use

The `0xio-x-prices` Worker makes all CoinGecko API requests. The iOS application does not store a CoinGecko API key.

The default value of `MARKET_SOURCE` is `coingecko`. With this setting, CoinGecko provides the price and chart data.

| CoinGecko endpoint | Worker route | Data shown in the application |
| --- | --- | --- |
| `/simple/price` | `/v1/prices`, `/v1/odds` | Current prices on Trade, Home, Lend, Predict, and widgets. It also provides data for Breadth and Stocks mood. |
| `/coins/{id}/market_chart` | `/v1/chart`, `/v1/market` | Price charts from 1 day to 1 year. It also provides the BTC 30-day volatility tile and its 30-day low, high, and last close. |
| `/coins/{id}/ohlc/range` (hourly data for 30 days) | `/v1/odds` | Daily volatility data for the Leverage odds Dynamic Island view, widget, and tile. |
| `/derivatives/underlyings` (or `/derivatives` if the first endpoint is not available) | `/v1/odds`, `/v1/crowding`, `/v1/market` | Funding and open interest data for Leverage odds, the Crowding widget and Dynamic Island view, and the funding and open interest tiles. |
| `/global` | `/v1/market`, `/v1/mood`, `/v1/pulse` | BTC dominance, current Crypto mood, and total crypto market value. |
| `/global/fear_and_greed_chart` | `/v1/mood` | 30-day mood history. The mood widget and tile show data for yesterday and seven days ago. |
| CoinGecko onchain pool and token endpoints with volume breakdown | `/v1/flow` | DEX money flow. This includes the tokens with the highest 1-hour net buys, outflows, xStocks, and activity spikes. |
| CoinGecko onchain trending-pools endpoint | `/v1/pulse` | Trending decentralized exchange pools for the widget feed. |
| `/coins/{id}` | `/v1/flow` | Mint addresses for tokenized stocks. The Worker reads these addresses from CoinGecko instead of storing them in the code. |

## Wallet and blockchain integration

- **Wallet:** Users sign in with email, Apple, or a passkey through Privy. Privy creates an embedded wallet on the user's device. The application uses this wallet to sign transactions. It stores each cache and setting with the related network and wallet address.
- **On-chain data:** The Money flow feed reads decentralized exchange pools through the CoinGecko onchain API. The widget and Dynamic Island view use this data to show buys and sells.
- **Trading:**
  - **Prediction markets:** Predict sends trades to the `pm-AMM` program through the keyless RPC Worker. Users can buy, sell, change sides, redeem a pair, and claim funds. The application groups markets by category, based on their names.
  - **Crypto perpetual contracts:** Users can trade BTC, ETH, and SOL perpetual contracts on Velocity. These positions use USDT as collateral. The application sends these trades through the same RPC Worker.
  - **Jupiter Perps:** The application can use Jupiter Perps when a wallet cannot open an account on Velocity. Jupiter Perps uses USDC collateral. A keeper fills the requests. The maximum leverage is 20x.
  - **Lending:** The application sends deposits, withdrawals, borrows, and repayments to Kamino Lend.
  - **Stock perpetual contracts:** No trading venue is available for stock perpetual contracts at this time.
  - **Test data:** The application uses practice data only in the simulator. Start the simulator with `-XMockData` to enable this data.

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

The iOS application has one SwiftUI target, one local Swift package for application logic, and one widget extension. The Workers read data, check invite codes, and send push updates. The Workers do not sign transactions.

### App

The application code is in `0xio-x-app/App`. The main entry points are `XApp.swift` and `RootView.swift`.

- `Screens/` contains the sign-in and invite screens, Home, Trade and Perp, Predict, Lend, Profile, and payment sheets.
- `Services/` contains sign-in, the trade engine, signals, Dynamic Island, push, and alert services.
- `Components/` contains shared views.

Each transaction flow shows the exact transaction data before signing. The user must review the data, slide to confirm, and pass Face ID authentication.

The application lock is in Profile under Security. It requests Face ID, Touch ID, or the device passcode when the user starts the application and after the application has been in the background for 30 seconds.

The application supports these alerts:

- **Funding:** Sends an alert when the Prices Worker reports an 8-hour funding rate that moves against an open BTC, ETH, or SOL perpetual position.
- **Money in:** Detects SOL and USDC transfers into the wallet when another account signs the transfer.
- **Price alerts:** Users can set an upper and a lower price for each asset. An alert can activate again after the price moves back by 0.5%.

These three alert types run while the application is open or while iOS runs it in the background.

The Push Worker receives the following data so it can send updates:

- Lending positions and their reserves.
- Predict and World positions, the token that starts a Predict push, and active countdowns.
- Each Jupiter take-profit and stop-loss request. The application removes a request before it cancels, replaces, or closes that request.
- The Velocity account and order IDs for orders that are about to be cancelled.
- Keeper requests and their direction.

### XKit

`0xio-x-app/XKit` is a local Swift package. It does not contain user interface code.

It contains data models and formatting, liquidation calculations, leverage-odds calculations, lending calculations, `pm-AMM` calculations, transaction review creation, alerts, signal decoders, the market data client, and network and wallet-address scoping.

### Perpetual contracts on Velocity

`XKit/Sources/XKit/Perp` reads the Velocity program without using the Velocity SDK. The program ID is `vELoC1audYbSYVRXn1vPaV8Axoa9oU6BYmNGZZBDZ1P` on both devnet and mainnet.

The code reads State, perpetual and spot markets, Pyth Lazer oracles, the zero-copy User account, and builder escrow accounts. It finds these accounts by PDA and market index. It reads oracle addresses and the quote mint from the market accounts.

The code builds these transactions:

- Place and take market orders. The AMM fills the order in the same transaction. The order must fill in full or it does not fill. The limit sets the maximum slippage price.
- Close a position with a reduce-only order.
- Deposit and withdraw funds.
- Create the account and approve the builder during the first trade.

The margin, PnL, funding, and liquidation-price calculations follow the Velocity program. Shared test vectors compare these calculations with the Velocity SDK, including values at micro-USDT precision.

The application code is in `App/Services/Perp` and `App/Screens/Perp`. The application displays Velocity markets without a Test tag. Stock perpetual contracts have no trading venue, so the application keeps the Test tag for them.

The program ID is fixed in the code. The builder wallet, builder fee, and region gate come from the Worker's `/v1/perp/config` route. Perpetual trading remains disabled on a network until the Worker provides its configuration for that network.

### Perpetual contracts on Jupiter

`XKit/Sources/XKit/Perp/Jupiter*` builds Jupiter Perps keeper requests from the program IDL.

It supports open, decrease, close, take-profit, stop-loss, and cancel requests. Its fee, borrow, liquidation, and PnL calculations match the values reported by Jupiter.

On mainnet, the application uses Jupiter Perps when the wallet does not have a Velocity account and Velocity does not accept new accounts. The application tracks each request until the keeper fills or rejects it.

### Order changes and swaps

The application edits open Velocity limit, take-profit, and stop-loss orders with the program's `modify_order` instruction.

For Jupiter, the application edits take-profit and stop-loss requests with `update_decrease_position_request2`. If the request size changes, the application cancels and replaces the request in one transaction.

Before the user signs an edit, the application shows the old and new values.

`XKit/Sources/XKit/Swap` uses the Jupiter swap API for spot swaps. The base URL is `X_SWAP_URL` in `Config/X.xcconfig`.

The swap process is:

1. Get a quote.
2. Get a legacy swap transaction.
3. Decode the transaction.
4. Check the transaction against the quote. The checks include the fee payer, programs, token accounts, mints, amounts, slippage, and platform fees.
5. Verify the mints on chain.
6. Build the transaction review.
7. Sign with Privy and send the transaction through the RPC Worker.
8. Wait for transaction confirmation.

The application does not add a 0xio swap fee at this time.

### World prediction markets

`XKit/Sources/XKit/World` reads World prediction markets through the RPC Worker's `/v1/world/*` routes. World documentation is available at https://docs.world.xyz.

The code reads and decodes events, markets, order books, YES price history, and positions. It also reads the category board and chain configuration from `/v1/config`. The chain configuration includes the program, authority, CASH mint, and region. The application keeps the last valid configuration if it cannot get a new one.

Before a trade can use a market account, `WorldMarketAccount.verify` checks the account owner, authority, settlement mint, token mints, and PDA.

On mainnet, Predict lists World markets first. When the user views Home or a market page, the application receives live YES prices through the RPC Worker's `/v1/world/ws` socket. The socket uses World's `world_prices` channel. The API key stays in the Worker. If the socket is not available, the application polls the order book.

#### World trades

The trading code is in `World/WorldTrade.swift`, `App/Services/Predict/WorldTrading.swift`, and `App/Screens/Predict/WorldTradeSheet.swift`.

- **Buy YES and Buy NO:** The user pays with CASH or USDC. World adds the swap step when required.
- **Sell:** The application closes the position for CASH before the market is resolved.

The application requests an order quote through `/v1/world/order` after the user has not entered a new value for 250 milliseconds.

The application builds a transaction review only after it completes these checks:

1. Verify the market account on chain.
2. Decode the version-0 transaction and its address lookup tables. The application gets the tables through its RPC and checks their owner and active state.
3. Check the transaction with `WorldTrade.review`. The fee payer must be the user's wallet. The signers must be the user's wallet and Lander. The required signer slots must be empty. The transaction can use only the compute budget program, World's router, and the wallet's own associated token accounts.
4. Check that the market ledger, token mints, and the wallet's input and output accounts match the market and trade side.
5. Check that the router's amount, quoted output, slippage, and fee scale match the order. The application includes a 0xio fee only when the fee account is supplied by `/v1/config`.
6. Simulate the transaction. The simulation must show that the transaction sends the exact payment amount and receives at least the minimum output amount.

The review shows the payment amount, shares received, average price, minimum output, 0xio fee, network fee, market, and trade side.

The user must slide to confirm and pass Face ID authentication. Privy then signs the transaction. The application checks that the signed transaction keeps the original message and Lander's empty signer slot. It also checks the transaction scope. The RPC Worker's `/v1/world/send` route then sends the transaction to Lander.

The application checks for confirmation through its RPC until the order's last valid block height. If the result is not clear, the application displays **Not confirmed**. It does not offer the user an option to send the transaction again.

World redeems winnings automatically. Profile shows **Redeeming** and then **Redeemed** rows from World activity. World positions and CASH balances are included in the Home and Profile totals.

### Home

Users can move these sections by pressing and holding them: Total, Positions, Lend, Happening, and Market.

- **Lend:** Shows one row for each deposit and borrow. Each row shows the amount, APY, and value. The section shows account health below the borrow positions and a live counter for earnings today. The section is hidden when the user has no lending position. While data loads, the application keeps the row count for each network and wallet address.
- **Happening:** Shows the World market with the most trades during the last five minutes. The selected market changes only after another market leads for three consecutive updates. The section also shows the three markets that will close soonest, with countdowns in seconds. The section is hidden on devnet and in regions where World is blocked.
- **Total chart:** Provides 1W, 1M, 1Y, and All ranges. The application creates portfolio snapshots on the device. It creates no more than one snapshot per hour for each network and wallet address. It keeps daily snapshots that are more than 35 days old. It stores no more than 2,000 points. A range appears only when the application has enough real data for that range.

### Lending on Kamino

`XKit/Sources/XKit/Lend` reads Kamino Lend without using its SDK. The Kamino program ID is `KLend2g3cP87fffoy8q1mQqGKjrxjC8boSyAYavgmjD` on both devnet and mainnet.

The code reads and decodes LendingMarket, Reserve, and Obligation accounts. It also reads the market authority, user metadata, obligation, referrer and farm PDAs, Pyth and Scope prices, and the rent sysvar.

For each deposit, withdrawal, borrow, or repayment, the code builds one legacy transaction. The transaction can include these instructions, in this order:

1. Compute budget.
2. Create or use the token account. The transaction wraps and unwraps SOL when required.
3. Create user metadata and an obligation during first use.
4. Create the farm account when the reserve uses a farm.
5. Refresh every reserve in the obligation.
6. Refresh the obligation.
7. Run the version-2 lending action.

Shared test vectors compare instruction data and accounts with the Kamino lending SDK. Position, borrow-limit, and health calculations follow the Kamino program. The calculations use deposits multiplied by LTV and liquidation threshold, and debt multiplied by the borrow factor.

The application code is in `App/Services/Lend` and `App/Screens/Lend`. It displays on-chain markets without the Test tag.

The Lend tab sorts markets as follows:

1. The market with the highest Earn APY among active markets that have deposit capacity and at least $100,000 supplied.
2. SOL and USDC.
3. All other markets in the order provided by the market list.

The first market also shows a live estimate of the earnings on $1,000 since 00:00 UTC. When the user selects a market, the application opens its Supply and Borrow sheet.

The program ID is fixed in the code. The `/v1/lend` route on the Worker provides markets, reserves, the referrer, and the region gate. The Worker keeps the last valid copy for each network.

On mainnet, the Worker provides Kamino's main market and other large markets. These include JLP, xStocks, Jito, and other markets with more than $20 million supplied. The Worker reads the market list from Kamino and checks the markets on chain.

The application reads each market and its obligation in two batched requests. It skips a market if its owner does not match the first market owner. If the same asset is available in several markets, the application shows each market name in parentheses. For example: `USDC (JLP)`.

Home, Profile, and Lend show the total deposits and borrows across markets. They show the lowest health value across the markets. Each action, borrow-capacity calculation, and health calculation uses the reserve's own market and obligation.

Kamino uses all deposits in a market as collateral for all borrows in that market. To prevent an asset from backing its own borrow in the same market, the application applies these rules:

- The user cannot borrow an asset that the user has deposited in that market.
- The user cannot deposit an asset that the user owes in that market.

If the user's region is blocked, only Withdraw and Repay actions remain available.

### XLive

`0xio-x-app/Live` is the widget extension. It contains the Leverage odds, Money flow, Crowding, Crypto mood, Lend, Positions, and Predict widgets. It also contains the Live Activities for the Lock Screen and Dynamic Island.

### Configuration

`0xio-x-app/Config` contains Info property lists, entitlements, and example xcconfig files.

The application gets market data through the Prices Worker. It does not store a market-data provider key in the application.

### Workers

Each Worker folder has its own README:

- [Prices Worker](0xio-x-prices)
- [Invites Worker](0xio-x-invites)
- [Push Worker](0xio-x-push)

## License

The software is proprietary. All rights are reserved. The source code is public for review. Hackathon judges can build and run the application and Workers to evaluate the submission. See [LICENSE](LICENSE).

The only runtime package in the application is the [Privy Swift SDK](https://github.com/privy-io/privy-ios). It uses the MIT license.
