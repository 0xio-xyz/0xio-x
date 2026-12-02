import Foundation

public enum Base58 {
    static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
    static let index: [Character: Int] = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) })

    public static func encode(_ bytes: [UInt8]) -> String {
        let zeros = bytes.prefix { $0 == 0 }.count
        var digits: [Int] = []
        for b in bytes {
            var carry = Int(b)
            for i in digits.indices {
                carry += digits[i] << 8
                digits[i] = carry % 58
                carry /= 58
            }
            while carry > 0 { digits.append(carry % 58); carry /= 58 }
        }
        return String(repeating: "1", count: zeros) + String(digits.reversed().map { alphabet[$0] })
    }

    public static func decode(_ s: String) -> [UInt8]? {
        let zeros = s.prefix { $0 == "1" }.count
        var bytes: [Int] = []
        for ch in s {
            guard let v = index[ch] else { return nil }
            var carry = v
            for i in bytes.indices {
                carry += bytes[i] * 58
                bytes[i] = carry & 0xff
                carry >>= 8
            }
            while carry > 0 { bytes.append(carry & 0xff); carry >>= 8 }
        }
        return Array(repeating: 0, count: zeros) + bytes.reversed().map { UInt8($0) }
    }
}

public enum SolanaAddress {
    public static func isValid(_ s: String) -> Bool {
        guard (32...44).contains(s.count), let b = Base58.decode(s) else { return false }
        return b.count == 32
    }

    public static func middleCut(_ s: String, keep: Int = 6) -> String {
        guard s.count > keep * 2 + 3 else { return s }
        return String(s.prefix(keep)) + "..." + String(s.suffix(keep))
    }
}
