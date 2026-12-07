import SwiftUI
import XKit

struct DotSkeleton: View {
    let width: CGFloat
    var body: some View {
        Canvas { ctx, size in
            var x: CGFloat = 0
            while x + 3 <= size.width {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 3, height: 9), cornerRadius: 1), with: .color(X.off))
                x += 4.5
            }
        }
        .frame(width: width, height: 9)
        .accessibilityHidden(true)
    }
}

struct HealthDots: View {
    let health: Double
    var ink = false
    var body: some View {
        let n = max(1, Int((min(1, max(0, (health - 1) / 2)) * 20).rounded())), low = health < 1.5
        let on = low ? (ink ? Color(hex: 0x8FA2FF) : X.accent) : ink ? X.paper : X.ink, off = ink ? Color(hex: 0x3A3A3C) : X.off
        HStack(spacing: 2.5) {
            ForEach(0..<20, id: \.self) { i in
                RoundedRectangle(cornerRadius: 0.7).fill(i < n ? on : off).frame(width: 3, height: 3)
            }
        }
        .animation(X.easeOut, value: n)
        .accessibilityHidden(true)
    }
}

struct HomeLendRow: Identifiable, Equatable {
    let reserve: String
    let symbol: String
    let amount: String
    let apy: Double
    let value: Double
    let borrowed: Bool
    var id: String { (borrowed ? "b:" : "d:") + reserve }
}

extension AppModel {
    var homeLendRows: [HomeLendRow] {
        let p = lend.position, r = lend.byAddress
        let b = p.borrows.sorted { $0.value > $1.value }.compactMap { h in r[h.reserve].map { HomeLendRow(reserve: h.reserve.base58, symbol: $0.name, amount: LendFmt.q(h.amount, lend.label($0)), apy: $0.borrowAPY, value: h.value, borrowed: true) } }
        let d = p.deposits.sorted { $0.value > $1.value }.compactMap { h in r[h.reserve].map { HomeLendRow(reserve: h.reserve.base58, symbol: $0.name, amount: LendFmt.q(h.amount, lend.label($0)), apy: $0.supplyAPY, value: h.value, borrowed: false) } }
        return b + d
    }

    var lendEarnPerDay: Double {
        let r = lend.byAddress
        return lend.position.deposits.reduce(0) { $0 + $1.value * (r[$1.reserve]?.supplyAPY ?? 0) } / 365
    }

    var homeLendShape: [Int] {
        guard let s = scope else { return [0, 0] }
        if lend.loaded, !lend.failed {
            let p = lend.position, v = [p.borrows.count, p.deposits.count]
            UserDefaults.standard.set(v, forKey: s.key("home-lend-shape"))
            return v
        }
        return (UserDefaults.standard.array(forKey: s.key("home-lend-shape")) as? [Int]).flatMap { $0.count == 2 ? $0 : nil } ?? [0, 0]
    }

    var homeLendShown: Bool { homeLendShape.reduce(0, +) > 0 }
}

struct HomeLend: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ready = model.lend.loaded && !model.lend.failed, rows = model.homeLendRows, shape = model.homeLendShape
        let borrows = ready ? rows.filter(\.borrowed) : [], deposits = ready ? rows.filter { !$0.borrowed } : []
        let nb = ready ? borrows.count : shape[0], nd = ready ? deposits.count : shape[1]
        VStack(spacing: 0) {
            if nb > 0 {
                head("Borrows")
                if ready { ForEach(borrows) { row($0) } } else { ForEach(0..<nb, id: \.self) { _ in shell(96) } }
                health(ready ? model.lend.position.health : nil)
            }
            if nd > 0 {
                head("Deposits")
                if ready { ForEach(deposits) { row($0) } } else { ForEach(0..<nd, id: \.self) { i in shell(i % 2 == 0 ? 80 : 104) } }
            }
        }
        .background(RaisedShape(radius: 16, small: true))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(model.lend.stale ? 0.45 : 1)
        .animation(X.fade, value: model.lend.stale)
        .task(id: model.scope) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if model.tab == .home, model.pushes.isEmpty { await model.lend.refresh() }
            }
        }
    }

    func head(_ t: String) -> some View {
        HStack(spacing: 10) {
            Text(t).frame(maxWidth: .infinity, alignment: .leading)
            Text("APY").frame(width: 52, alignment: .trailing)
            Text("Value").frame(width: 84, alignment: .trailing)
        }
        .font(.x(.caption)).foregroundStyle(X.muted)
        .padding(.horizontal, 12).frame(height: 26)
    }

    func row(_ r: HomeLendRow) -> some View {
        Button { model.openLendMarket(r.reserve) } label: {
            HStack(spacing: 10) {
                CoinIcon(symbol: r.symbol, size: 24)
                Text(r.amount).font(.x(.body)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                Text(LendFmt.pct(r.apy)).font(.x(.body)).monospacedDigit().lineLimit(1).fixedSize().frame(width: 52, alignment: .trailing)
                Rolling(text: (r.borrowed ? "-" : "") + Format.usd(r.value), font: .x(.body)).fixedSize().frame(width: 84, alignment: .trailing)
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 12).frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .accessibilityElement(children: .combine)
    }

    func health(_ h: Double?) -> some View {
        Button { model.openLendPositions() } label: {
            HStack(spacing: 10) {
                Text("Health").font(.x(.body)).fixedSize()
                if let h { HealthDots(health: h) } else { DotSkeleton(width: 50) }
                Spacer(minLength: 8)
                Rolling(text: LendFmt.h(h), font: .x(.body), color: (h ?? 9) < 1.5 ? X.accent : X.ink).fixedSize().frame(width: 84, alignment: .trailing)
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 12).frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .disabled(h == nil)
    }

    func shell(_ w: CGFloat) -> some View {
        HStack(spacing: 10) {
            Circle().fill(X.well).frame(width: 24, height: 24)
            DotSkeleton(width: w).frame(maxWidth: .infinity, alignment: .leading)
            DotSkeleton(width: 36)
            Color.clear.frame(width: 4)
            DotSkeleton(width: 56)
        }
        .padding(.horizontal, 12).frame(height: 44)
    }
}

struct LendEarned: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ready = model.lend.loaded && !model.lend.failed
        HStack(spacing: 8) {
            Text("Earned today").font(.x(.caption)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
            Group {
                if ready {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let at = model.lend.stale ? (frozen ?? ctx.date) : ctx.date
                        Rolling(text: "+" + Format.usd(model.lendEarnPerDay * LendBrowse.secondsToday(at, calendar: .current) / 86_400, digits: 6), font: .x(.value, .semibold), color: X.up)
                    }
                } else {
                    DotSkeleton(width: 84)
                }
            }
            .frame(minWidth: 84, alignment: .trailing)
            .fixedSize()
            Chevron().stroke(X.muted, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 8, height: 13).frame(width: 16, height: 32)
        }
        .onChange(of: model.lend.stale) { _, s in frozen = s ? Date() : nil }
    }

    @State private var frozen: Date?
}

struct Chevron: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.19, y: r.minY + r.height * 0.12))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.81, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.19, y: r.maxY - r.height * 0.12))
        return p
    }
}
