import Foundation

public struct Mulberry32: Sendable {
    var a: UInt32

    public init(seed: Int) { a = UInt32(truncatingIfNeeded: seed) }

    public mutating func next() -> Double {
        a = a &+ 0x6D2B79F5
        var t = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296
    }

    public mutating func gauss() -> Double {
        var u = 0.0
        while u == 0 { u = next() }
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * next())
    }
}
