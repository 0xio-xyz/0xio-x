import Foundation

public enum LendBrowse {
    // A market needs this much supplied before it can be called the best rate, so a dust market with a wild APY never wins.
    public static let bestMinSuppliedUSD = 100_000.0
    public static let examplePrincipalUSD = 1_000.0
    public static let gridCount = 8

    public static func supplied(_ r: KaminoReserve, price: Double) -> Double { r.totalSupply / r.scale * price }
    public static func borrowed(_ r: KaminoReserve, price: Double) -> Double { r.borrowed / r.scale * price }

    public static func best(_ reserves: [KaminoReserve], price: (KaminoReserve) -> Double) -> KaminoReserve? {
        reserves
            .filter { $0.active && $0.depositRoom > 0 && $0.supplyAPY > 0 && supplied($0, price: price($0)) >= bestMinSuppliedUSD }
            .max { a, b in a.supplyAPY != b.supplyAPY ? a.supplyAPY < b.supplyAPY : a.name > b.name }
    }

    public static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    public static func featured(_ reserves: [KaminoReserve]) -> [KaminoReserve] {
        let list = KaminoReserve.listOrder(reserves.filter(\.active))
        return KaminoReserve.pinned.compactMap { k in list.first { $0.name.uppercased() == k } }
    }

    public static func rest(_ reserves: [KaminoReserve]) -> [KaminoReserve] {
        let top = Set(featured(reserves).map(\.address))
        return KaminoReserve.listOrder(reserves.filter(\.active)).filter { !top.contains($0.address) }
    }

    public static func secondsToday(_ now: Date, calendar: Calendar = utc) -> Double {
        max(0, now.timeIntervalSince(calendar.startOfDay(for: now)))
    }

    public static func earnedToday(apy: Double, seconds: Double, principal: Double = examplePrincipalUSD) -> Double {
        max(0, principal * apy * seconds / KaminoProgram.secondsPerYear)
    }
}
