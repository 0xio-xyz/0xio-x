import Foundation

public protocol MarketProvider: Sendable {
    func catalog() async throws -> Catalog
    func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio
    func practicePortfolio(for scope: Scope) async throws -> Portfolio
    func watchlist(for scope: Scope) async throws -> [String]
    func history(for scope: Scope, range: HistoryRange) async throws -> [Double]
}

public enum ProviderError: Error, Equatable { case unavailable }

public struct UnavailableProvider: MarketProvider {
    public init() {}
    public func catalog() async throws -> Catalog { throw ProviderError.unavailable }
    public func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio { throw ProviderError.unavailable }
    public func practicePortfolio(for scope: Scope) async throws -> Portfolio { throw ProviderError.unavailable }
    public func watchlist(for scope: Scope) async throws -> [String] { throw ProviderError.unavailable }
    public func history(for scope: Scope, range: HistoryRange) async throws -> [Double] { throw ProviderError.unavailable }
}

public struct MockMarketProvider: MarketProvider {
    public init() {}

    public func catalog() async throws -> Catalog { Self.catalog }

    public func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio {
        isNew ? .empty : Self.portfolio
    }

    public func practicePortfolio(for scope: Scope) async throws -> Portfolio { Portfolio(cash: 10_000) }


    public func watchlist(for scope: Scope) async throws -> [String] { ["NVDA", "SOL"] }

    public func history(for scope: Scope, range: HistoryRange) async throws -> [Double] { HistoryShape.relative(range) }

    public static let volume24h = 1_240_700_000.0

    public static let address = "7xKXtg2CW87d97TXJSDpbD5jBkheTqA83TZRuJosgAsU"

    public static let catalog = Catalog(
        network: Network(id: "solana-mainnet", name: "Solana"),
        assets: [
            Asset(symbol: "AAPL", name: "Apple", kind: .stock, price: 355.58, dayChange: 0.0043, seed: 3, volatility: 0.006, maxLeverage: 25, maintenance: 0.02, ltv: 0.5, liquidationThreshold: 0.6, quantityDigits: 4),
            Asset(symbol: "NVDA", name: "Nvidia", kind: .stock, price: 149.30, dayChange: -0.0391, seed: 7, volatility: 0.009, maxLeverage: 25, maintenance: 0.02, ltv: 0.5, liquidationThreshold: 0.6, quantityDigits: 4),
            Asset(symbol: "TSLA", name: "Tesla", kind: .stock, price: 380.14, dayChange: -0.0118, seed: 11, volatility: 0.012, maxLeverage: 25, maintenance: 0.02, ltv: 0.45, liquidationThreshold: 0.55, quantityDigits: 4),
            Asset(symbol: "SPY", name: "S&P 500", kind: .stock, price: 716.70, dayChange: -0.0029, seed: 5, volatility: 0.004, maxLeverage: 25, maintenance: 0.02, ltv: 0.6, liquidationThreshold: 0.7, quantityDigits: 4),
            Asset(symbol: "BTC", name: "Bitcoin", kind: .crypto, price: 60873, dayChange: 0.0291, seed: 13, volatility: 0.008, maxLeverage: 50, maintenance: 0.01, ltv: 0.7, liquidationThreshold: 0.78, quantityDigits: 6),
            Asset(symbol: "ETH", name: "Ethereum", kind: .crypto, price: 1700.85, dayChange: 0.0263, seed: 17, volatility: 0.01, maxLeverage: 50, maintenance: 0.01, ltv: 0.7, liquidationThreshold: 0.78, quantityDigits: 5),
            Asset(symbol: "SOL", name: "Solana", kind: .crypto, price: 71.19, dayChange: 0.0322, seed: 19, volatility: 0.013, maxLeverage: 50, maintenance: 0.01, ltv: 0.65, liquidationThreshold: 0.75, quantityDigits: 3),
        ],
        stables: ["USDC": 0.9994, "USDT": 0.9989],
        perps: [
            "AAPL": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: -4, funding: 0.000011, fundingVolatility: 0.000009, bookStep: 0.0004, bookBase: 40, nextFundingMinutes: 38, leverageMark: 5),
            "NVDA": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: 5, funding: -0.000008, fundingVolatility: 0.000010, bookStep: 0.0004, bookBase: 90, nextFundingMinutes: 38, leverageMark: 5),
            "TSLA": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: -3, funding: 0.000017, fundingVolatility: 0.000012, bookStep: 0.0004, bookBase: 35, nextFundingMinutes: 38, leverageMark: 5),
            "SPY": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: 2, funding: 0.000006, fundingVolatility: 0.000005, bookStep: 0.0002, bookBase: 25, nextFundingMinutes: 38, leverageMark: 5),
            "BTC": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: 3, funding: 0.000042, fundingVolatility: 0.000028, bookStep: 0.0001, bookBase: 0.6, nextFundingMinutes: 38, leverageMark: 10),
            "ETH": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: -6, funding: 0.000031, fundingVolatility: 0.000020, bookStep: 0.0002, bookBase: 8, nextFundingMinutes: 38, leverageMark: 10),
            "SOL": PerpParams(minLeverage: 1, leverageStep: 0.1, indexBps: 4, funding: 0.000052, fundingVolatility: 0.000030, bookStep: 0.0003, bookBase: 180, nextFundingMinutes: 38, leverageMark: 10),
        ],
        fees: Fees(spot: 0.002, perpTaker: 0.0005, perpMaker: 0.0002, ramp: 0.01, networkSOL: 0.000005, ringSOL: 0.00002),
        leverageSteps: [1, 2, 3, 5, 10],
        fiat: [
            FiatCurrency(code: "USD", name: "US dollar", symbol: "$", perUSDC: 1, digits: 2, methods: ["Apple Pay", "Card", "ACH"], quick: [50, 100, 500], locale: "en_US"),
            FiatCurrency(code: "EUR", name: "Euro", symbol: "€", perUSDC: 0.92, digits: 2, methods: ["Apple Pay", "SEPA", "Card"], quick: [50, 100, 500], locale: "en_IE"),
            FiatCurrency(code: "NGN", name: "Nigerian naira", symbol: "₦", perUSDC: 1540, digits: 0, methods: ["Bank transfer", "Card"], quick: [50000, 150000, 500000], locale: "en_US"),
            FiatCurrency(code: "KES", name: "Kenyan shilling", symbol: "KSh ", perUSDC: 129.3, digits: 0, methods: ["M-Pesa"], quick: [5000, 10000, 50000], locale: "en_US"),
            FiatCurrency(code: "ZAR", name: "South African rand", symbol: "R ", perUSDC: 17.9, digits: 2, methods: ["Instant EFT", "Card"], quick: [500, 1000, 5000], locale: "en_US"),
            FiatCurrency(code: "INR", name: "Indian rupee", symbol: "₹", perUSDC: 84.6, digits: 0, methods: ["UPI"], quick: [2000, 5000, 20000], locale: "en_IN"),
            FiatCurrency(code: "IDR", name: "Indonesian rupiah", symbol: "Rp ", perUSDC: 15880, digits: 0, methods: ["QRIS", "Bank transfer"], quick: [500000, 1000000, 5000000], locale: "id_ID"),
        ],
        privateAssets: ["SOL", "USDC", "USDT", "BTC", "ETH"],
        recipients: [
            Recipient(name: "kai.sol", address: "6anbDQNCcVh2f6okexjaX1VGj6tEnizJ1kV5UTBS8Zhi", hasPrivateBalance: true),
            Recipient(name: SolanaAddress.middleCut("Borqy3dEjw9az7Uj9nW69A9ZDansFGHWEggUx7tkv44f", keep: 4), address: "Borqy3dEjw9az7Uj9nW69A9ZDansFGHWEggUx7tkv44f", hasPrivateBalance: false),
        ],
        feed: FeedParams(minMs: 1000, maxMs: 3000, move: 0.12, appendEvery: 4),
        codeSeconds: 24
    )

    public static let portfolio = Portfolio(
        cash: 1240.18,
        holdings: ["AAPL": 4.2, "NVDA": 0.5, "SOL": 3.1, "BTC": 0.018],
        positions: [
            Position(id: "p-sol", symbol: "SOL", side: .long, size: 15, entry: 68.5, margin: 342.5, funding: -0.84),
            Position(id: "p-tsla", symbol: "TSLA", side: .short, size: 2, entry: 392, margin: 392, funding: 0.12),
        ],
        orders: [PerpOrder(id: "o-btc", symbol: "BTC", side: .long, size: 0.01, price: 59500, leverage: 3)],
        fills: [
            Fill(id: "f1", symbol: "TSLA", side: .short, kind: .open, size: 2, price: 392, fee: 0.39, pnl: nil, hoursAgo: 9),
            Fill(id: "f2", symbol: "SOL", side: .long, kind: .open, size: 15, price: 68.5, fee: 0.51, pnl: nil, hoursAgo: 30),
            Fill(id: "f3", symbol: "ETH", side: .long, kind: .close, size: 0.3, price: 1752, fee: 0.26, pnl: 18.6, hoursAgo: 41),
        ],
        supplied: ["USDC": 1000, "SOL": 12.5, "NVDA": 6],
        borrowed: ["USDC": 600],
        collateral: ["SOL", "NVDA"],
        privateBalances: ["SOL": 4.2, "USDC": 350],
        privateHistory: [
            PrivateEntry(id: "h1", kind: .sentPrivately, symbol: "USDC", amount: 120, counterparty: "kai.sol", when: "Yesterday"),
            PrivateEntry(id: "h2", kind: .madePrivate, symbol: "SOL", amount: 4.2, counterparty: "", when: "Nov 24"),
            PrivateEntry(id: "h3", kind: .madePrivate, symbol: "USDC", amount: 470, counterparty: "", when: "Nov 22"),
        ],
        lendEarned: 41.27,
        lendPaid: 12.84,
        predictions: MockPrediction.positions
    )
}
