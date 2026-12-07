import SwiftUI
import XKit

struct UseDial: View {
    let fraction: Double
    let size: CGFloat
    var onInk = false
    static let count = 36

    var body: some View {
        let n = Self.count, lit = Int((min(1, max(0, fraction)) * Double(n)).rounded())
        let on = onInk ? X.paper : X.ink, off = onInk ? X.paper.opacity(0.16) : X.off
        ZStack {
            Canvas { ctx, sz in
                let r = sz.width / 2 - 6, cx = sz.width / 2, cy = sz.height / 2
                for i in 0..<n {
                    let a = Double.pi * 0.75 + Double.pi * 1.5 * Double(i) / Double(n - 1)
                    let rect = CGRect(x: cx + r * cos(a) - 2, y: cy + r * sin(a) - 2, width: 4, height: 4)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(i < lit ? on : off))
                }
            }
            Text(Format.apy(fraction, digits: 0)).font(.system(size: max(11, size * 0.19), weight: .bold)).monospacedDigit().foregroundStyle(on).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Format.apy(fraction, digits: 0) + " used")
    }
}

struct LendLogo: View {
    let name: String
    let size: CGFloat
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.logos.missing(name) {
            Text(String(name.prefix(4))).font(.system(size: size * 0.28, weight: .bold)).foregroundStyle(X.paper).lineLimit(1).minimumScaleFactor(0.5)
                .padding(.horizontal, 3)
                .frame(width: size, height: size)
                .background(Circle().fill(X.ink))
                .accessibilityHidden(true)
        } else {
            CoinIcon(symbol: name, size: size)
        }
    }
}

struct LendDotRow: View {
    let fraction: Double
    let columns: Int
    var on: Color = X.ink
    var off: Color = X.off

    var body: some View {
        let lit = Int((min(1, max(0, fraction)) * Double(columns * 2)).rounded())
        HStack(spacing: 1.5) {
            ForEach(0..<columns, id: \.self) { c in
                VStack(spacing: 1.5) {
                    ForEach(0..<2, id: \.self) { k in
                        RoundedRectangle(cornerRadius: 0.6).fill(c * 2 + k < lit ? on : off).frame(width: 3, height: 3)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct LendSummary: View {
    static let height: CGFloat = 98
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, p = store.position, used = p.used
        let raw = p.netAPY(store.byAddress), n = abs(raw) < 0.00005 ? 0 : raw
        Button { model.openLendPositions() } label: {
            VStack(alignment: .leading, spacing: 10) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        cell("Supplied", Format.usd(p.deposited))
                        cell("Borrowed", Format.usd(p.borrowed))
                    }
                    GridRow {
                        cell("Net APY", Format.percent(n), n > 0 ? X.up : n < 0 ? X.down : X.ink)
                        cell("Capacity", Format.apy(used, digits: 0) + " used")
                    }
                }
                LendDotRow(fraction: used, columns: 40).frame(height: 7.5)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height)
            .raised(22)
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityHint("Opens positions")
    }

    func cell(_ label: String, _ value: String, _ color: Color = X.ink) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.x(.caption)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
            Rolling(text: value, font: .x(.title), color: color).fixedSize().layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct LendStart: View {
    let best: KaminoReserve?
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                LendDotRow(fraction: 0, columns: 8, off: Color(hex: 0xD6D4CB))
                Text(best == nil ? " " : "No deposits").font(.x(.body)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let b = best {
                Button { model.sheet = .lendInfo(b.id) } label: {
                    Text("Start with " + b.name).font(.x(.value, .semibold)).foregroundStyle(X.paper).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 28)
                }
                .buttonStyle(DepthPress(radius: 14, ink: true))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: LendSummary.height)
        .background(WellShape(radius: 22))
    }
}

struct LendHero: View {
    let reserve: KaminoReserve?
    var failed = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    @State private var onScreen = true

    var body: some View {
        let r = reserve
        Button { if let r { model.sheet = .lendInfo(r.id) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Best rate right now").font(.x(.value, .semibold)).foregroundStyle(X.paper).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(X.paper.opacity(0.12), in: Capsule())
                    Spacer(minLength: 0)
                    UseDial(fraction: r?.utilization ?? 0, size: 52, onInk: true).opacity(r == nil ? 0.4 : 1)
                }
                .frame(height: 52)
                HStack(spacing: 14) {
                    Group {
                        if let r { LendLogo(name: r.name, size: 64) } else { Circle().fill(X.paper.opacity(0.12)).frame(width: 64, height: 64) }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(r.map { Format.apy($0.supplyAPY) } ?? " ").font(.x(.display)).tracking(-0.6).monospacedDigit()
                            .foregroundStyle(X.paper).lineLimit(1).minimumScaleFactor(0.8).frame(height: 64)
                        Text(r.map { "Earn APY on " + model.lend.label($0) } ?? " ").font(.x(.body)).foregroundStyle(X.inkUp)
                            .lineLimit(1).truncationMode(.tail).frame(height: 20)
                    }
                }
                .padding(.top, 6)
                ticker(r).padding(.top, 16)
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(InkShape(radius: 28))
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .disabled(r == nil)
        .onGeometryChange(for: Bool.self) { g in
            let f = g.frame(in: .global)
            return f.maxY > 0 && f.minY < UIScreen.main.bounds.height
        } action: { onScreen = $0 }
    }

    func ticker(_ r: KaminoReserve?) -> some View {
        let paused = still || !onScreen || phase != .active || model.tab != .lend || !model.pushes.isEmpty
        return HStack(spacing: 8) {
            Text(failed && r == nil ? "Could not reach Solana" : Format.usd(LendBrowse.examplePrincipalUSD, digits: 0) + " here earned today")
                .font(.x(.value)).foregroundStyle(failed && r == nil ? X.inkDown : X.inkLabel).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if let r {
                TimelineView(.animation(minimumInterval: 1, paused: paused)) { ctx in
                    Text(Format.usd(LendBrowse.earnedToday(apy: r.supplyAPY, seconds: LendBrowse.secondsToday(ctx.date)), digits: 6))
                        .font(.x(.title)).monospacedDigit().foregroundStyle(X.paper).lineLimit(1).fixedSize()
                }
                .layoutPriority(1)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(X.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct LendFeatureCard: View {
    let reserve: KaminoReserve?
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = reserve
        Button { if let r { model.sheet = .lendInfo(r.id) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    if let r { LendLogo(name: r.name, size: 40) } else { Circle().fill(X.well).frame(width: 40, height: 40) }
                    Spacer(minLength: 0)
                    UseDial(fraction: r?.utilization ?? 0, size: 46)
                }
                .frame(height: 46)
                Text(r.map(model.lend.label) ?? " ").font(.x(.body)).lineLimit(1).truncationMode(.tail).frame(height: 20).padding(.top, 10)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        apy
                        Text("earn").font(.x(.value, .semibold)).foregroundStyle(X.up).fixedSize()
                    }
                    apy
                }
                .frame(height: 38, alignment: .leading)
                .padding(.top, 2)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Borrow").font(.x(.value)).foregroundStyle(X.muted).lineLimit(1)
                    Text(r.map { $0.canBorrow ? Format.apy($0.borrowAPY) : "Off" } ?? " ").font(.x(.value, .semibold)).monospacedDigit().fixedSize()
                }
                .frame(height: 18)
                .padding(.top, 4)
            }
            .foregroundStyle(X.ink)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raised(24)
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .disabled(r == nil)
        .opacity(r == nil ? 0.5 : 1)
    }

    var apy: some View {
        Text(reserve.map { Format.apy($0.supplyAPY) } ?? " ").font(.x(.display)).tracking(-0.6).lineLimit(1).fixedSize()
    }
}

struct LendGridCard: View {
    let reserve: KaminoReserve?
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = reserve
        Button { if let r { model.sheet = .lendInfo(r.id) } } label: {
            HStack(spacing: 8) {
                if let r { LendLogo(name: r.name, size: 26) } else { Circle().fill(X.well).frame(width: 26, height: 26) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(r.map(model.lend.label) ?? " ").font(.x(.value, .semibold)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        Text(r.map { Format.apy($0.supplyAPY) } ?? " ").font(.x(.body)).fixedSize().layoutPriority(1)
                    }
                    .frame(height: 18)
                    Text(r.map { Format.apy($0.utilization, digits: 0) + " used" } ?? " ").font(.x(.caption, .semibold)).foregroundStyle(X.muted).lineLimit(1).frame(height: 15)
                }
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 10).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raised(18, small: true)
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .disabled(r == nil)
        .opacity(r == nil ? 0.5 : 1)
    }
}

struct LendMarketSheet: View {
    let key: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, r = store.reserve(key)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                LendLogo(name: r?.name ?? key, size: 52)
                Text(r.map(store.label) ?? key).font(.x(.display)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                UseDial(fraction: r?.utilization ?? 0, size: 56)
            }
            .frame(height: 44)
            HStack(spacing: 8) {
                tile("Earn APY", r.map { Format.apy($0.supplyAPY) } ?? " ", X.up)
                tile("Borrow APY", r.map { $0.canBorrow ? Format.apy($0.borrowAPY) : "Off" } ?? " ", X.ink)
            }
            .padding(.top, 8)
            VStack(spacing: 0) {
                let price = r.map(store.price) ?? 0
                row("Total supplied", r.map { Format.usdShort(LendBrowse.supplied($0, price: price)) })
                row("Total borrowed", r.map { Format.usdShort(LendBrowse.borrowed($0, price: price)) })
                row("Utilisation", r.map { Format.apy($0.utilization, digits: 1) })
                row("Max LTV", r.map { $0.ltv > 0 ? Format.apy(Double($0.ltv) / 100, digits: 0) : "Not collateral" })
                row("Liquidation at", r.map { Format.apy(Double($0.liquidationThreshold) / 100, digits: 0) })
                row("Price", r.map { _ in Format.usd(price, digits: price >= 10 ? 2 : 4) })
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(X.raise, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.top, 16)
            if let r { actions(r).padding(.top, 14) } else { Color.clear.frame(height: 44).padding(.top, 14) }
        }
        .foregroundStyle(X.ink)
        .padding(.horizontal, 14).padding(.top, 22).padding(.bottom, Self.floating ? 20 : 30)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
            let h = $0 - (Self.floating ? Self.safeBottom : 0)
            if abs(model.lendInfoHeight - h) > 0.5 { model.lendInfoHeight = h }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    // iOS 26 floats partial sheets and adds the bottom safe area to the detent, so it comes off the measured height.
    static var floating: Bool { if #available(iOS 26.0, *) { true } else { false } }
    static var safeBottom: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }

    @ViewBuilder func actions(_ r: KaminoReserve) -> some View {
        let p = model.lend.position(r), k = r.id
        let owes = p.borrow(r.address) > 1e-12, holds = p.deposit(r.address) > 0
        let other = p.deposits.contains { $0.reserve != r.address && (model.lend.byAddress[$0.reserve]?.canBeCollateral ?? false) }
        HStack(spacing: 8) {
            PrimaryButton(title: "Supply", enabled: r.active && !owes) { model.sheet = .lend(.deposit, k) }
            if r.canBorrow {
                PrimaryButton(title: "Borrow", enabled: !holds, dark: false) { model.sheet = other ? .lend(.borrow, k) : .collateralPick(k) }
            }
        }
    }

    func tile(_ label: String, _ value: String, _ color: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            tileLine(label, value, color)
            tileLine(label.replacingOccurrences(of: " APY", with: ""), value, color)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(X.well, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    func tileLine(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.x(.value)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Text(value).font(.x(.title)).tracking(-0.3).foregroundStyle(color).fixedSize()
        }
    }

    func row(_ label: String, _ value: String?) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.x(.body, .regular)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(value ?? " ").font(.x(.body, .medium)).monospacedDigit().lineLimit(1).fixedSize().layoutPriority(1)
        }
        .frame(height: 44)
        .accessibilityElement(children: .combine)
    }
}
