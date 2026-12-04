import Foundation

public enum AssetKind: String, Sendable, Codable { case stock, crypto }

public struct Asset: Sendable, Identifiable, Equatable, Codable {
    public let symbol: String
    public let name: String
    public let kind: AssetKind
    public let mint: String?
    public let price: Double
    public let dayChange: Double
    public let seed: Int?
    public let volatility: Double?
    public let maxLeverage: Double?
    public let maintenance: Double?
    public let ltv: Double?
    public let liquidationThreshold: Double?
    public let quantityDigits: Int
    public var id: String { symbol }

    public init(symbol: String, name: String, kind: AssetKind, mint: String? = nil, price: Double, dayChange: Double, seed: Int? = nil, volatility: Double? = nil, maxLeverage: Double? = nil, maintenance: Double? = nil, ltv: Double? = nil, liquidationThreshold: Double? = nil, quantityDigits: Int) {
        self.symbol = symbol; self.name = name; self.kind = kind; self.mint = mint; self.price = price; self.dayChange = dayChange; self.seed = seed
        self.volatility = volatility; self.maxLeverage = maxLeverage; self.maintenance = maintenance; self.ltv = ltv
        self.liquidationThreshold = liquidationThreshold; self.quantityDigits = quantityDigits
    }

    public static func quantityDigits(price: Double) -> Int {
        guard price.isFinite, price > 0 else { return 4 }
        return max(2, min(8, Int(log10(price).rounded(.up)) + 1))
    }
}

public struct PerpParams: Sendable, Equatable, Codable {
    public let minLeverage: Double
    public let leverageStep: Double
    public let indexBps: Double
    public let funding: Double
    public let fundingVolatility: Double
    public let bookStep: Double
    public let bookBase: Double
    public let nextFundingMinutes: Int
    public let leverageMark: Double

    public init(minLeverage: Double, leverageStep: Double, indexBps: Double, funding: Double, fundingVolatility: Double, bookStep: Double, bookBase: Double, nextFundingMinutes: Int, leverageMark: Double) {
        self.minLeverage = minLeverage; self.leverageStep = leverageStep; self.indexBps = indexBps; self.funding = funding
        self.fundingVolatility = fundingVolatility; self.bookStep = bookStep; self.bookBase = bookBase; self.nextFundingMinutes = nextFundingMinutes
        self.leverageMark = leverageMark
    }
}

public struct FiatCurrency: Sendable, Identifiable, Equatable, Codable {
    public let code: String
    public let name: String
    public let symbol: String
    public let perUSDC: Double
    public let digits: Int
    public let methods: [String]
    public let quick: [Double]
    public let locale: String
    public var id: String { code }
    public init(code: String, name: String, symbol: String, perUSDC: Double, digits: Int, methods: [String], quick: [Double], locale: String) {
        self.code = code; self.name = name; self.symbol = symbol; self.perUSDC = perUSDC; self.digits = digits; self.methods = methods; self.quick = quick; self.locale = locale
    }
}

public struct Recipient: Sendable, Identifiable, Equatable, Codable {
    public let name: String
    public let address: String
    public let hasPrivateBalance: Bool
    public var id: String { address }
    public init(name: String, address: String, hasPrivateBalance: Bool) { self.name = name; self.address = address; self.hasPrivateBalance = hasPrivateBalance }
}

public struct Fees: Sendable, Equatable, Codable {
    public let spot: Double
    public let perpTaker: Double
    public let perpMaker: Double
    public let ramp: Double
    public let networkSOL: Double
    public let ringSOL: Double
    public init(spot: Double, perpTaker: Double, perpMaker: Double, ramp: Double, networkSOL: Double, ringSOL: Double) {
        self.spot = spot; self.perpTaker = perpTaker; self.perpMaker = perpMaker; self.ramp = ramp; self.networkSOL = networkSOL; self.ringSOL = ringSOL
    }
}

public struct FeedParams: Sendable, Equatable, Codable {
    public let minMs: Int
    public let maxMs: Int
    public let move: Double
    public let appendEvery: Int
    public init(minMs: Int, maxMs: Int, move: Double, appendEvery: Int) { self.minMs = minMs; self.maxMs = maxMs; self.move = move; self.appendEvery = appendEvery }
}

public struct Network: Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct Catalog: Sendable, Equatable, Codable {
    public let network: Network
    public let assets: [Asset]
    public let stables: [String: Double]
    public let perps: [String: PerpParams]
    public let fees: Fees?
    public let leverageSteps: [Double]
    public let fiat: [FiatCurrency]
    public let privateAssets: [String]
    public let recipients: [Recipient]
    public let feed: FeedParams?
    public let codeSeconds: Int?

    public init(network: Network, assets: [Asset], stables: [String: Double], perps: [String: PerpParams] = [:], fees: Fees? = nil, leverageSteps: [Double] = [], fiat: [FiatCurrency] = [], privateAssets: [String] = [], recipients: [Recipient] = [], feed: FeedParams? = nil, codeSeconds: Int? = nil) {
        self.network = network; self.assets = assets; self.stables = stables; self.perps = perps
        self.fees = fees; self.leverageSteps = leverageSteps; self.fiat = fiat; self.privateAssets = privateAssets; self.recipients = recipients
        self.feed = feed; self.codeSeconds = codeSeconds
    }

    public func asset(_ symbol: String) -> Asset? { assets.first { $0.symbol == symbol } }
    public func isStable(_ symbol: String) -> Bool { stables[symbol] != nil }
    public func canGoPrivate(_ symbol: String) -> Bool { privateAssets.contains(symbol) && asset(symbol)?.kind != .stock }
    public func fiat(_ code: String) -> FiatCurrency? { fiat.first { $0.code == code } }
}

public enum Side: String, Sendable, Codable { case long, short
    public var sign: Double { self == .long ? 1 : -1 }
}

public struct Position: Sendable, Identifiable, Equatable, Codable {
    public let id: String
    public let symbol: String
    public let side: Side
    public let size: Double
    public let entry: Double
    public var margin: Double
    public var funding: Double
    public init(id: String, symbol: String, side: Side, size: Double, entry: Double, margin: Double, funding: Double = 0) {
        self.id = id; self.symbol = symbol; self.side = side; self.size = size; self.entry = entry; self.margin = margin; self.funding = funding
    }
    public var leverage: Double { margin > 0 ? size * entry / margin : 0 }
}

public struct PerpOrder: Sendable, Identifiable, Equatable, Codable {
    public let id: String
    public let symbol: String
    public let side: Side
    public let size: Double
    public let price: Double
    public let leverage: Double
    public init(id: String, symbol: String, side: Side, size: Double, price: Double, leverage: Double) {
        self.id = id; self.symbol = symbol; self.side = side; self.size = size; self.price = price; self.leverage = leverage
    }
}

public struct Fill: Sendable, Identifiable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case open, close }
    public let id: String
    public let symbol: String
    public let side: Side
    public let kind: Kind
    public let size: Double
    public let price: Double
    public let fee: Double
    public let pnl: Double?
    public let hoursAgo: Double
    public init(id: String, symbol: String, side: Side, kind: Kind, size: Double, price: Double, fee: Double, pnl: Double?, hoursAgo: Double) {
        self.id = id; self.symbol = symbol; self.side = side; self.kind = kind; self.size = size; self.price = price; self.fee = fee; self.pnl = pnl; self.hoursAgo = hoursAgo
    }
}

public struct PrivateEntry: Sendable, Identifiable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case madePrivate, sentPrivately, madePublic, sentPublic }
    public let id: String
    public let kind: Kind
    public let symbol: String
    public let amount: Double
    public let counterparty: String
    public let when: String
    public init(id: String, kind: Kind, symbol: String, amount: Double, counterparty: String, when: String) {
        self.id = id; self.kind = kind; self.symbol = symbol; self.amount = amount; self.counterparty = counterparty; self.when = when
    }
}

public struct Portfolio: Sendable, Equatable, Codable {
    public var cash: Double
    public var holdings: [String: Double]
    public var positions: [Position]
    public var orders: [PerpOrder]
    public var fills: [Fill]
    public var supplied: [String: Double]
    public var borrowed: [String: Double]
    public var collateral: [String]
    public var privateBalances: [String: Double]
    public var privateHistory: [PrivateEntry]
    public var lendEarned: Double = 0
    public var lendPaid: Double = 0
    public var predictions: [PredictPosition] = []

    public init(cash: Double = 0, holdings: [String: Double] = [:], positions: [Position] = [], orders: [PerpOrder] = [], fills: [Fill] = [], supplied: [String: Double] = [:], borrowed: [String: Double] = [:], collateral: [String] = [], privateBalances: [String: Double] = [:], privateHistory: [PrivateEntry] = [], lendEarned: Double = 0, lendPaid: Double = 0, predictions: [PredictPosition] = []) {
        self.cash = cash; self.holdings = holdings; self.positions = positions; self.orders = orders; self.fills = fills
        self.supplied = supplied; self.borrowed = borrowed; self.collateral = collateral; self.privateBalances = privateBalances; self.privateHistory = privateHistory; self.lendEarned = lendEarned; self.lendPaid = lendPaid
        self.predictions = predictions
    }

    public static let empty = Portfolio()

    public var withoutLending: Portfolio {
        var p = self
        p.supplied = [:]; p.borrowed = [:]; p.collateral = []; p.lendEarned = 0; p.lendPaid = 0
        return p
    }
}

public struct Scope: Sendable, Hashable, Codable {
    public let network: String
    public let address: String
    public init(network: String, address: String) { self.network = network; self.address = address }
    public var key: String { network + ":" + address }
    public func key(_ name: String, token: String? = nil) -> String {
        [name, network, address, token].compactMap { $0 }.joined(separator: ":")
    }
}

public enum ScopeError: Error, Equatable { case changed }

public extension Scope {
    func assertSame(_ other: Scope) throws { if other != self { throw ScopeError.changed } }
}
