import SwiftUI
import XKit

enum LendFmt {
    static func q(_ n: Double, _ k: String) -> String { Format.group(n, digits: k == "BTC" ? 4 : n >= 1000 ? 0 : 2) + " " + k }
    static func pct(_ x: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f%%", x * 100) }
    static func big(_ n: Double) -> String {
        n >= 1e9 ? String(format: "$%.2fB", n / 1e9) : n >= 1e6 ? String(format: "$%.2fM", n / 1e6) : n >= 1e3 ? String(format: "$%.2fk", n / 1e3) : Format.usd(n, digits: n < 10 ? 2 : 0)
    }
    static func h(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "None" }
    static func digits(_ r: KaminoReserve, price: Double) -> Int { min(r.decimals, price >= 1000 ? 6 : price >= 10 ? 4 : 2) }
}

extension X {
    static let inkLabel = Color(hex: 0xC9C7BF)
    static let inkOff = Color(hex: 0x3A3A3C)
    static let inkUp = Color(hex: 0x5FD39A)
    static let inkDown = Color(hex: 0xFF8A96)
}

struct Dots: View {
    let fraction: Double
    let count: Int
    var height: CGFloat = 10
    var onInk = false
    var body: some View {
        let on = Int((min(1, max(0, fraction)) * Double(count)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i == on - 1 ? (onInk ? X.islandValue : X.accent) : i < on ? (onInk ? X.paper : X.ink) : (onInk ? X.inkOff : X.off))
                    .frame(height: height)
            }
        }
        .animation(X.easeOut, value: on)
        .accessibilityHidden(true)
    }
}

struct LendView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if store.blocked {
                    if !store.position.isEmpty { LendPortfolio().padding(.top, 6) }
                    Text("Lend is not available in your region").font(.x(17, .bold)).foregroundStyle(X.muted)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    if !store.position.isEmpty { LendPortfolio().padding(.top, 6) }
                    Text("Markets").font(.x(20, .heavy)).frame(height: 26).padding(.top, store.position.isEmpty ? 6 : 22).padding(.bottom, 8)
                    HStack(spacing: 10) {
                        Text("Asset").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Earn APY").frame(width: 76, alignment: .trailing)
                        Text("Borrow APY").frame(width: 88, alignment: .trailing)
                    }
                    .font(.x(13, .bold)).foregroundStyle(X.muted).lineLimit(1)
                    .padding(.horizontal, 16).padding(.bottom, 6)
                    .accessibilityHidden(true)
                    if store.reserves.isEmpty {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8).fill(X.well).frame(height: 24).padding(.horizontal, 16).frame(height: 56)
                        }
                        .opacity(0.6)
                        Text(store.loaded && store.failed ? "Could not reach Solana" : " ").font(.x(14, .semibold)).foregroundStyle(X.down)
                            .frame(maxWidth: .infinity).frame(height: 24)
                    } else {
                        ForEach(store.markets) { MarketRowLD(reserve: $0) }
                    }
                }
                Color.clear.frame(height: 120)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
        }
        .scrollIndicators(.hidden)
        .background(X.paper)
        .refreshable { await model.lend.refresh() }
    }
}

struct LendPortfolio: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, p = store.position
        let h = p.health, used = p.used, raw = p.netAPY(store.byAddress), n = abs(raw) < 0.00005 ? 0 : raw
        Button { model.openLendPositions() } label: {
            let cells: [Cell] = [
                Cell(label: "Deposited", value: Format.usd(p.deposited)),
                Cell(label: "Borrowed", value: Format.usd(p.borrowed)),
                Cell(label: "Net APY", value: (n < 0 ? "" : "+") + LendFmt.pct(n, 2), color: n < 0 ? X.inkDown : X.inkUp),
            ] + (h.map { [Cell(label: "Health", value: LendFmt.h($0), dots: (min(1, max(0, ($0 - 1) / 2)), 20))] } ?? [])
              + (p.allowed > 0 ? [Cell(label: "Borrow capacity", value: LendFmt.pct(used, 0) + " used", dots: (used, 12))] : [])
            Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 0) {
                ForEach(Array(stride(from: 0, to: cells.count, by: 2)), id: \.self) { i in
                    GridRow {
                        cell(cells[i])
                        if i + 1 < cells.count { cell(cells[i + 1]) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(InkShape(radius: 22))
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityHint("Opens positions")
    }

    struct Cell {
        let label: String
        let value: String
        var color: Color = X.paper
        var dots: (Double, Int)? = nil
    }

    func cell(_ c: Cell) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(c.label).font(.x(12, .semibold)).foregroundStyle(X.inkLabel).lineLimit(1)
            HStack(spacing: 8) {
                Rolling(text: c.value, font: .x(17, .heavy), color: c.color).fixedSize()
                if let d = c.dots { Dots(fraction: d.0, count: d.1, height: 8, onInk: true).frame(maxWidth: 64) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct MarketRowLD: View {
    let reserve: KaminoReserve
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = reserve, k = r.name, px = model.lend.price(r)
        let earn = LendFmt.pct(r.supplyAPY), owe = r.canBorrow ? LendFmt.pct(r.borrowAPY) : " "
        let label = k + " price " + Format.usd(px) + " Earn APY " + earn + (r.canBorrow ? " Borrow APY " + owe : "")
        Button { model.openLendMarket(r.id) } label: {
            let price = Rolling(text: Format.usd(px, digits: px >= 1000 ? 0 : 2), font: .x(15, .semibold), tick: px).fixedSize()
            HStack(spacing: 10) {
                CoinIcon(symbol: k, size: 28)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(k).font(.x(17, .heavy)).fixedSize()
                        price
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(k).font(.x(16, .heavy)).truncationMode(.tail)
                        price
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(earn).font(.x(22, .heavy)).foregroundStyle(X.up).fixedSize().frame(width: 76, alignment: .trailing)
                Text(owe).font(.x(22, .heavy)).fixedSize().frame(width: 88, alignment: .trailing)
            }
            .lineLimit(1)
            .foregroundStyle(X.ink)
            .padding(.horizontal, 16)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}

struct LendNav: View {
    let back: String
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 4) {
            Button { model.pop() } label: { XIcon(name: .back, size: 20).frame(width: 44, height: 44) }
                .pressable(0.9).accessibilityLabel("Back")
            Text(back).font(.x(17, .bold))
        }
        .frame(height: 44)
        .padding(.leading, -10)
    }
}

struct LiRow<Mid: View, After: View>: View {
    let label: String
    var value: String = ""
    var valueColor: Color = X.ink
    var onInk = false
    @ViewBuilder var mid: Mid
    @ViewBuilder var after: After

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.x(15, .semibold)).foregroundStyle(onInk ? X.inkLabel : X.muted).lineLimit(1).truncationMode(.tail)
            mid
            if !value.isEmpty {
                Spacer(minLength: 0)
                Text(value).font(.x(17, .heavy)).foregroundStyle(valueColor).lineLimit(1).fixedSize().monospacedDigit()
            }
            after
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }
}

extension LiRow where Mid == EmptyView, After == EmptyView {
    init(label: String, value: String, valueColor: Color = X.ink, onInk: Bool = false) {
        self.label = label; self.value = value; self.valueColor = valueColor; self.onInk = onInk; mid = EmptyView(); after = EmptyView()
    }
}

struct LendPositionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, p = store.position, rs = store.byAddress
        let bks = p.borrows.sorted { $0.value > $1.value }
        let dks = p.deposits.sorted { $0.value > $1.value }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LendNav(back: "Lend")
                Text("Positions").font(.x(34, .heavy)).tracking(-0.7).frame(height: 44).padding(.top, 4).padding(.bottom, 10)
                if !bks.isEmpty {
                    header("Borrows", "APY", "Value")
                    VStack(spacing: 0) {
                        ForEach(bks, id: \.reserve) { b in
                            let r = rs[b.reserve]
                            Button { model.openLendMarket(b.reserve.base58) } label: {
                                prow(LendFmt.q(b.amount, r?.name ?? ""), LendFmt.pct(r?.borrowAPY ?? 0), Format.usd(b.value))
                                    .foregroundStyle(X.ink).contentShape(Rectangle())
                            }
                            .buttonStyle(RowStyle())
                        }
                        LiRow(label: "Health", value: LendFmt.h(p.health)) { Dots(fraction: ((p.health ?? 1) - 1) / 2, count: 20) } after: { EmptyView() }
                    }
                    .padding(.vertical, 4).raised(20)
                }
                if !dks.isEmpty {
                    header("Deposits", "APY", "Value")
                    VStack(spacing: 0) {
                        ForEach(dks, id: \.reserve) { d in
                            let r = rs[d.reserve]
                            Button { model.openLendMarket(d.reserve.base58) } label: {
                                prow(LendFmt.q(d.amount, r?.name ?? ""), LendFmt.pct(r?.supplyAPY ?? 0), Format.usd(d.value))
                                    .foregroundStyle(X.ink).contentShape(Rectangle())
                            }
                            .buttonStyle(RowStyle())
                        }
                    }
                    .padding(.vertical, 4).raised(20)
                }
                Color.clear.frame(height: 60)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }

    func header(_ a: String, _ b: String, _ c: String) -> some View {
        HStack(spacing: 12) {
            Text(a).font(.x(17, .heavy)).foregroundStyle(X.ink).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 76, alignment: .trailing)
            Text(c).frame(width: 84, alignment: .trailing)
        }
        .font(.x(13, .bold)).foregroundStyle(X.muted).lineLimit(1)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    func prow(_ a: String, _ b: String, _ c: String) -> some View {
        HStack(spacing: 12) {
            Text(a).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 76, alignment: .trailing)
            Text(c).frame(width: 84, alignment: .trailing)
        }
        .font(.x(16, .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        .padding(.horizontal, 16).frame(minHeight: 50)
    }
}

struct LendMarketView: View {
    let symbol: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, r = store.reserve(symbol), p = store.position
        let price = r.map(store.price) ?? 0, k = r?.name ?? symbol
        let dep = r.map { p.deposit($0.address) } ?? 0, bor = r.map { p.borrow($0.address) } ?? 0
        let fromPositions = model.pushes.count > 1
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LendNav(back: fromPositions ? "Positions" : "Lend")
                    HStack(alignment: .center, spacing: 10) {
                        CoinIcon(symbol: k, size: 32)
                        Text(k).font(.x(34, .heavy)).tracking(-0.7).lineLimit(1)
                        Spacer(minLength: 4)
                        Rolling(text: Format.usd(price), font: .x(20, .bold), tick: price).fixedSize()
                    }
                    .frame(height: 44).padding(.top, 4).padding(.bottom, 10)
                    if dep > 0 || bor > 0 {
                        VStack(spacing: 0) {
                            if dep > 0 {
                                ViewThatFits(in: .horizontal) {
                                    LiRow(label: "Deposited", value: LendFmt.q(dep, k), valueColor: X.paper, onInk: true) { EmptyView() } after: { withdraw(wide: false) }
                                    VStack(spacing: 0) {
                                        LiRow(label: "Deposited", value: LendFmt.q(dep, k), valueColor: X.paper, onInk: true)
                                        withdraw(wide: true).padding(.horizontal, 16).padding(.bottom, 10)
                                    }
                                }
                            }
                            if bor > 0 { LiRow(label: "Borrowed", value: LendFmt.q(bor, k), valueColor: X.paper, onInk: true) }
                            if let hh = p.health { LiRow(label: "Health", value: LendFmt.h(hh), valueColor: X.paper, onInk: true) { Dots(fraction: (hh - 1) / 2, count: 20, onInk: true) } after: { EmptyView() } }
                        }
                        .padding(.vertical, 4)
                        .background(InkShape(radius: 20))
                        .padding(.bottom, 8)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            stat("Earn APY", r.map { LendFmt.pct($0.supplyAPY) } ?? " ", ink: true)
                            stat("Borrow APY", r.map { $0.canBorrow ? LendFmt.pct($0.borrowAPY) : "Off" } ?? " ", ink: false)
                        }
                        VStack(spacing: 8) {
                            stat("Earn APY", r.map { LendFmt.pct($0.supplyAPY) } ?? " ", ink: true)
                            stat("Borrow APY", r.map { $0.canBorrow ? LendFmt.pct($0.borrowAPY) : "Off" } ?? " ", ink: false)
                        }
                    }
                    .padding(.bottom, 8)
                    .opacity(r == nil ? 0.5 : 1)
                    VStack(spacing: 0) {
                        LiRow(label: "Total deposits", value: r.map { LendFmt.big($0.totalSupply / $0.scale * price) } ?? " ")
                        LiRow(label: "Total borrows", value: r.map { LendFmt.big($0.borrowed / $0.scale * price) } ?? " ")
                        LiRow(label: "Available liquidity", value: r.map { LendFmt.big(Double($0.available) / $0.scale * price) } ?? " ")
                        LiRow(label: "Utilization", value: r.map { LendFmt.pct($0.utilization) } ?? " ") { Dots(fraction: r?.utilization ?? 0, count: 20) } after: { EmptyView() }
                        LiRow(label: "Liquidity fee", value: r.map { LendFmt.pct(Double($0.protocolTakeRate) / 100, 0) } ?? " ")
                        LiRow(label: "Borrow up to", value: r.map { LendFmt.pct(Double($0.ltv) / 100, 0) } ?? " ")
                        LiRow(label: "Liquidation at", value: r.map { LendFmt.pct(Double($0.liquidationThreshold) / 100, 0) } ?? " ")
                    }
                    .padding(.vertical, 4).raised(20)
                    .opacity(r == nil ? 0.5 : 1)
                    Color.clear.frame(height: 150)
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            #if DEBUG
            .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
            #endif
            if let r { LendActionBar(reserve: r) }
        }
    }

    func withdraw(wide: Bool) -> some View {
        Button { model.sheet = .lend(.withdraw, symbol) } label: {
            Text("Withdraw").font(.x(15, .semibold)).foregroundStyle(X.paper).lineLimit(1).fixedSize()
                .padding(.horizontal, 16).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
                .background(X.paper.opacity(0.12), in: Capsule())
        }
        .pressable(0.96)
    }

    func stat(_ label: String, _ value: String, ink: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.x(13, .bold)).foregroundStyle(ink ? X.inkLabel : X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Text(value).font(.x(24, .heavy)).foregroundStyle(ink ? X.inkUp : X.ink).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background { if ink { InkShape(radius: 18) } else { RaisedShape(radius: 18) } }
    }
}

struct LendActionBar: View {
    let reserve: KaminoReserve
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = reserve, k = r.id, p = model.lend.position
        let owes = p.borrow(r.address) > 1e-12, holds = p.deposit(r.address) > 0
        let other = p.deposits.contains { $0.reserve != r.address && (model.lend.byAddress[$0.reserve]?.canBeCollateral ?? false) }
        let open = !model.lend.blocked
        VStack(spacing: 6) {
            Text(open && r.canBorrow && holds && other && !owes ? "Withdraw your " + r.name + " deposit to borrow " + r.name : " ")
                .font(.x(13, .semibold)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.8).frame(height: 18)
            HStack(spacing: 8) {
                if open && !owes { PrimaryButton(title: "Deposit", enabled: r.active, height: 52) { model.sheet = .lend(.deposit, k) } }
                if open && r.canBorrow && !owes {
                    if other {
                        PrimaryButton(title: "Borrow", enabled: !holds, dark: false, height: 52) { model.sheet = .lend(.borrow, k) }
                    } else {
                        PrimaryButton(title: "Add collateral", dark: false, height: 52) { model.sheet = .collateralPick(k) }
                    }
                }
                if owes {
                    if open { PrimaryButton(title: "Borrow", enabled: other, dark: false, height: 52) { model.sheet = .lend(.borrow, k) } }
                    PrimaryButton(title: "Repay", height: 52) { model.sheet = .lend(.repay, k) }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
        .background(LinearGradient(stops: [.init(color: X.paper.opacity(0), location: 0), .init(color: X.paper, location: 0.25)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}
