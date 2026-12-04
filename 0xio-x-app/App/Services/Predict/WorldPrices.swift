import Foundation
import XKit

@MainActor
final class WorldPriceSocket {
    private let url: URL?
    private var task: URLSessionWebSocketTask?
    private var wanted: [String: Set<String>] = [:]
    private var sent: Set<String> = []
    private var attempt = 0
    private var off = false
    private var loop: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    var onTick: ((WorldTick) -> Void)?
    private(set) var live = false

    init(base: URL?) { url = base.flatMap(WorldSocket.url) }

    var all: Set<String> { Set(Array(wanted.values.reduce(into: Set<String>()) { $0.formUnion($1) }).sorted().prefix(WorldSocket.most)) }

    func want(_ owner: String, _ tickers: Set<String>) {
        wanted[owner] = tickers.isEmpty ? nil : tickers
        let next = all
        if next.isEmpty { close(); return }
        guard task != nil else { connect(); return }
        sync(next)
    }

    func stop() {
        wanted = [:]
        close()
    }

    private func close() {
        retry?.cancel(); retry = nil
        loop?.cancel(); loop = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        sent = []
        live = false
    }

    private func sync(_ next: Set<String>) {
        guard let t = task else { return }
        if let f = WorldSocket.frame(false, Array(sent.subtracting(next)).sorted()) { t.send(.string(f)) { _ in } }
        if let f = WorldSocket.frame(true, Array(next.subtracting(sent)).sorted()) { t.send(.string(f)) { _ in } }
        sent = next
    }

    private func connect() {
        guard !off, let url, task == nil, retry == nil else { return }
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        sync(all)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let m = try await t.receive()
                    guard let self, self.task === t else { return }
                    self.attempt = 0
                    self.live = true
                    if case .string(let s) = m, let tick = WorldTick.parse(s) { self.onTick?(tick) }
                } catch {
                    guard let self, self.task === t else { return }
                    self.failed(t)
                    return
                }
            }
        }
    }

    private func failed(_ t: URLSessionWebSocketTask) {
        let code = (t.response as? HTTPURLResponse)?.statusCode
        task = nil
        sent = []
        live = false
        if let code, [404, 426, 451].contains(code) { off = true; return }
        guard !all.isEmpty else { return }
        let wait = WorldSocket.backoff(attempt)
        attempt += 1
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            self.connect()
        }
    }
}
