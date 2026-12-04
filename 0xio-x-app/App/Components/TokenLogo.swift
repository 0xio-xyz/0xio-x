import CryptoKit
import SwiftUI
import UIKit
import XKit

@MainActor @Observable
final class LogoStore {
    private(set) var images: [String: UIImage] = [:]
    private(set) var failed: Set<String> = []
    private var sources: [String: (key: String, url: URL)] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("logos", isDirectory: true)

    func update(_ quotes: [String: LiveQuote], network: String, client: PricesClient) {
        var next = sources
        for (symbol, q) in quotes {
            guard let url = client.logoURL(q.logo) else { continue }
            let mint = q.mint ?? url.lastPathComponent
            next[symbol] = (network + ":" + mint, url)
        }
        if next.mapValues(\.key) != sources.mapValues(\.key) { sources = next }
    }

    func add(mints: [String: String], network: String, client: PricesClient) {
        var next = sources
        for (symbol, mint) in mints where next[symbol] == nil {
            guard let url = client.logoURL("/v1/logo/" + mint) else { continue }
            next[symbol] = (network + ":" + mint, url)
        }
        if next.mapValues(\.key) != sources.mapValues(\.key) { sources = next }
    }

    func missing(_ symbol: String) -> Bool { sources[symbol].map { failed.contains($0.key) } ?? true }

    func image(_ symbol: String) -> UIImage? {
        guard let s = sources[symbol] else { return nil }
        if let i = images[s.key] { return i }
        load(s.key, s.url)
        return nil
    }

    private func file(_ key: String) -> URL {
        dir.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private func load(_ key: String, _ url: URL) {
        guard !loading.contains(key) else { return }
        loading.insert(key)
        let path = file(key), dir = dir
        Task {
            if let d = try? Data(contentsOf: path), let i = UIImage(data: d) { images[key] = i; return }
            var r = URLRequest(url: url, timeoutInterval: 15)
            r.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (d, resp) = try? await URLSession.shared.data(for: r) else { loading.remove(key); return }
            guard (resp as? HTTPURLResponse)?.statusCode == 200, d.count < 1_000_000, let i = UIImage(data: d) else {
                if (resp as? HTTPURLResponse)?.statusCode == 404 { failed.insert(key) } else { loading.remove(key) }
                return
            }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? d.write(to: path, options: .atomic)
            images[key] = i
        }
    }
}
