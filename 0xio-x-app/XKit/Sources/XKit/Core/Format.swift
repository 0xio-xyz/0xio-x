import Foundation

public enum Format {
    public static func group(_ n: Double, digits: Int, locale: String = "en_US") -> String {
        let v = abs(n) < 0.5 * pow(10, Double(-digits)) ? 0 : n
        if v == 0 { return "0" }
        let f = NumberFormatter()
        f.locale = Locale(identifier: locale)
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.roundingMode = .halfUp
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    public static func priceDigits(_ p: Double) -> Int { p >= 10000 ? 0 : p >= 1 ? 2 : 4 }

    public static func usd(_ n: Double, digits: Int = 2) -> String {
        (n < 0 && abs(n) >= 0.5 * pow(10, Double(-digits)) ? "-$" : "$") + group(abs(n), digits: digits)
    }

    public static func price(_ p: Double) -> String { usd(p, digits: priceDigits(p)) }

    public static func signedUSD(_ n: Double) -> String { abs(n) < 0.005 ? "$0" : (n < 0 ? "-$" : "+$") + group(abs(n), digits: 2) }

    public static func percent(_ x: Double, digits: Int = 2) -> String {
        if abs(x * 100) < 0.5 * pow(10, Double(-digits)) { return "0%" }
        return (x < -0.5 * pow(10, Double(-(digits + 2))) ? "-" : "+") + String(format: "%.\(digits)f", abs(x * 100)) + "%"
    }

    public static func rate(_ x: Double) -> String { abs(x * 100) < 0.05 ? "0%" : String(format: "%.1f", x * 100) + "%" }

    public static func apy(_ x: Double, digits: Int = 2) -> String {
        abs(x * 100) < 0.5 * pow(10, Double(-digits)) ? "0%" : (x < 0 ? "-" : "") + String(format: "%.\(digits)f", abs(x * 100)) + "%"
    }

    public static func usdShort(_ n: Double) -> String {
        let a = abs(n)
        if a >= 1e9 { return "$" + group(n / 1e9, digits: 2) + "B" }
        if a >= 1e6 { return "$" + group(n / 1e6, digits: 1) + "M" }
        if a >= 1e3 { return "$" + group(n / 1e3, digits: 1) + "K" }
        return usd(n, digits: 0)
    }

    public static func funding(_ r: Double) -> String { abs(r * 100) < 0.00005 ? "0%" : (r < 0 ? "-" : "") + String(format: "%.4f", abs(r * 100)) + "%" }

    public static func quantity(_ q: Double, digits: Int) -> String {
        var s = group(q, digits: digits)
        guard s.contains(".") else { return s }
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    public static func compact(_ q: Double) -> String {
        if q >= 1e6 { return group(q / 1e6, digits: 1) + "M" }
        if q >= 1e4 { return group(q / 1e3, digits: 0) + "K" }
        return group(q, digits: q >= 100 ? 0 : 2)
    }

    public static func fiat(_ c: FiatCurrency, _ n: Double) -> String { c.symbol + group(n, digits: c.digits, locale: c.locale) }

    public static func fiatRate(_ c: FiatCurrency) -> String {
        c.symbol + group(c.perUSDC, digits: c.perUSDC.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2, locale: c.locale) + " per USDC"
    }

    public static func leverage(_ l: Double) -> String { String(format: "%.1fx", l) }

    public static func leverageShort(_ l: Double) -> String {
        l.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(l)) + "x" : String(format: "%.1fx", l)
    }

    public static func hoursAgo(_ h: Double) -> String {
        if h < 1 { return "Now" }
        if h < 24 { return "\(Int(h))h ago" }
        return "\(Int(h / 24))d ago"
    }

    public static func typedAmount(_ raw: String, prefix: String = "", suffix: String = "", locale: String = "en_US") -> String {
        let decSep = Locale(identifier: locale).decimalSeparator ?? "."
        let whole = Double(raw.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? "") ?? 0
        var s = group(raw.isEmpty ? 0 : whole, digits: 0, locale: locale)
        if let dot = raw.firstIndex(of: ".") { s += decSep + raw[raw.index(after: dot)...] }
        return prefix + s + suffix
    }
}
