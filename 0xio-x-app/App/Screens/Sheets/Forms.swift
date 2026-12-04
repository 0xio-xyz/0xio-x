import SwiftUI
import XKit

struct CashOutForm: View {
    let review: (MoneyAction) -> Void
    @Environment(AppModel.self) private var model
    @State private var code = "USD"
    @State private var method = ""
    @State private var amt = ""

    var body: some View {
        let f = model.catalog?.fiat(code)
        let v = AmountInput.value(amt)
        let fee = v * (model.catalog?.fees?.ramp ?? 0)
        let got = f.map { max(0, (v - fee) * $0.perUSDC) } ?? 0
        let action = MoneyAction.cashOut(currency: code, usdc: v, method: method)
        let check = model.quotes?.check(action) ?? .unsupported
        MoneyForm(amount: Format.typedAmount(amt, prefix: "$"), amountEmpty: amt.isEmpty, infoRows: 2,
                  button: check == .ok || check == .empty ? "Review" : CheckText.of(check), enabled: check == .ok && !method.isEmpty,
                  key: { amt = AmountInput.press($0, to: amt, maxDecimals: 2) }, go: { review(action) }) {
            HStack {
                Text("Cash out").font(.x(.title)).frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    ForEach(model.catalog?.fiat ?? []) { c in Button(c.code + " " + c.name) { code = c.code; method = c.methods.last ?? "" } }
                } label: {
                    HStack(spacing: 6) { Text(code).font(.x(.body)); XIcon(name: .expand, size: 12, color: X.ink) }
                        .foregroundStyle(X.ink).padding(.leading, 16).padding(.trailing, 12).frame(height: 40)
                        .background(RaisedShape(radius: 20, small: true))
                }
            }
        } slot1: {
            SubLine(text: "Available " + Format.usd(model.portfolio.cash) + " USDC") { amt = AmountInput.floor(model.portfolio.cash, decimals: 2) }
        } sub: {
            SubLine(text: "You get " + (f.map { Format.fiat($0, got) } ?? ""))
        } slot2: {
            Seg(items: (f?.methods ?? []).filter { $0 != "Apple Pay" }.map { ($0, $0) }, selection: $method, height: 44, font: .x(.value, .semibold))
        } info: { h in
            VStack(spacing: 0) {
                InfoRow(label: "Rate", value: f.map(Format.fiatRate) ?? "", height: h)
                InfoRow(label: "Fee", value: Format.usd(fee), height: h)
            }
        }
        .onAppear { if let f = model.catalog?.fiat(code) { method = f.methods.filter { $0 != "Apple Pay" }.first ?? "" } }
        .onChange(of: code) { _, c in method = model.catalog?.fiat(c)?.methods.filter { $0 != "Apple Pay" }.first ?? "" }
    }
}

struct CashForm: View {
    let review: (MoneyAction) -> Void
    @Environment(AppModel.self) private var model
    @State private var code = "USD"
    @State private var method = ""
    @State private var amt = ""
    @State private var toPrivate = false
    @State private var picking = false

    var body: some View {
        let f = model.catalog?.fiat(code)
        let v = AmountInput.value(amt)
        let fee = v * (model.catalog?.fees?.ramp ?? 0)
        let got = f.map { max(0, (v - fee) / $0.perUSDC) } ?? 0
        let action = MoneyAction.cash(currency: code, amount: v, method: method, toPrivate: toPrivate)
        ZStack(alignment: .topTrailing) {
            MoneyForm(amount: Format.typedAmount(amt, prefix: f?.symbol ?? "", locale: f?.locale ?? "en_US"), amountEmpty: amt.isEmpty, allowDot: (f?.digits ?? 2) > 0, infoRows: AppConfig.privacyEnabled ? 3 : 2,
                      button: "Review", enabled: v > 0 && !method.isEmpty,
                      key: { amt = AmountInput.press($0, to: amt, maxDecimals: f?.digits ?? 2) }, go: { review(action) }) {
                HStack {
                    Text("Add cash").font(.x(.title)).frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation(X.easeOut) { picking.toggle() } } label: {
                        HStack(spacing: 6) { Text(code).font(.x(.body)); Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)) }
                            .foregroundStyle(X.ink).padding(.leading, 16).padding(.trailing, 12).frame(height: 40).background(RaisedShape(radius: 20, small: true))
                    }
                    .pressable()
                }
            } slot1: {
                HStack(spacing: 6) {
                    ForEach(f?.quick ?? [], id: \.self) { qv in
                        ChipButton(title: Format.fiat(f!, qv), height: 28, font: .x(.value, .semibold)) { amt = AmountInput.floor(qv, decimals: f?.digits ?? 2) }
                    }
                }
            } sub: {
                SubLine(text: "You get " + Format.group(got, digits: 2) + " USDC")
            } slot2: {
                Seg(items: (f?.methods ?? []).map { ($0, $0) }, selection: $method, height: 44, font: .x(.value, .semibold))
            } info: { h in
                VStack(spacing: 0) {
                    InfoRow(label: "Rate", value: f.map(Format.fiatRate) ?? "", height: h)
                    InfoRow(label: "Fee", value: f.map { Format.fiat($0, fee) } ?? "", height: h)
                    if AppConfig.privacyEnabled {
                        Toggle(isOn: $toPrivate) { Text("Land as private").font(.x(.body, .medium)).foregroundStyle(X.muted) }
                            .tint(X.accent)
                            .frame(height: h)
                    }
                }
            }
            if picking {
                VStack(spacing: 0) {
                    ForEach(model.catalog?.fiat ?? []) { c in
                        Button {
                            code = c.code; method = c.methods.first ?? ""; amt = AmountInput.floor(c.quick.count > 1 ? c.quick[1] : 0, decimals: c.digits)
                            withAnimation(X.easeOut) { picking = false }
                        } label: {
                            HStack(spacing: 8) {
                                Text(c.code).font(.x(.body)).frame(width: 52, alignment: .leading)
                                Text(c.name).font(.x(.body, .regular)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(c.symbol.trimmingCharacters(in: .whitespaces)).font(.x(.body)).foregroundStyle(c.code == code ? X.paper : X.muted)
                            }
                            .foregroundStyle(c.code == code ? X.paper : X.ink)
                            .padding(.horizontal, 12).frame(height: 44)
                            .background(c.code == code ? X.ink : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(X.popover, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: Color(hex: 0x28261E).opacity(0.22), radius: 30, y: 20)
                .padding(.horizontal, 12)
                .padding(.top, 76)
                .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .onAppear {
            if let f = model.catalog?.fiat(code) { method = f.methods.first ?? ""; amt = AmountInput.floor(f.quick.count > 1 ? f.quick[1] : 0, decimals: f.digits) }
        }
    }
}

struct ShieldForm: View {
    let initialKind: PrivateKind
    let initialSymbol: String
    let review: (MoneyAction) -> Void
    @Environment(AppModel.self) private var model
    @State private var kind: PrivateKind = .makePrivate
    @State private var symbol = "SOL"
    @State private var amt = ""
    @State private var to = 0

    var body: some View {
        let c = model.catalog, q = model.quotes
        let recips = c?.recipients ?? []
        let r = kind == .send && to < recips.count ? recips[to] : nil
        let v = AmountInput.value(amt)
        let action = MoneyAction.shield(kind: kind, symbol: symbol, amount: v, recipient: r)
        let check = q?.check(action) ?? .unsupported
        let have = kind == .makePrivate ? (q?.publicBalance(symbol) ?? 0) : (model.portfolio.privateBalances[symbol] ?? 0)
        MoneyForm(amount: Format.typedAmount(amt, suffix: " " + symbol), amountEmpty: amt.isEmpty, slot2Height: kind == .send ? 112 : 44, infoRows: 0,
                  button: check == .ok || check == .empty ? (r?.hasPrivateBalance == false ? "Review public send" : "Review") : CheckText.of(check).replacingOccurrences(of: "Not enough ", with: kind == .makePrivate ? "Not enough public " : "Not enough private "),
                  enabled: check == .ok,
                  key: { amt = AmountInput.press($0, to: amt, maxDecimals: 4) }, go: { review(action) }) {
            Seg(items: [(PrivateKind.makePrivate, "Make private"), (PrivateKind.send, "Send"), (PrivateKind.makePublic, "Make public")], selection: $kind, height: 44)
        } slot1: {
            HStack(spacing: 6) {
                ForEach(c?.privateAssets ?? [], id: \.self) { s in
                    ChipButton(title: s, on: s == symbol, height: 28, font: .x(.value, .semibold)) { symbol = s; amt = "" }
                }
            }
        } sub: {
            SubLine(text: (kind == .makePrivate ? "Public " : "Private ") + Format.quantity(have, digits: 4) + " " + symbol) { amt = AmountInput.floor(have, decimals: 4) }
        } slot2: {
            if kind == .send {
                VStack(spacing: 8) {
                    ForEach(Array(recips.enumerated()), id: \.offset) { i, rc in
                        Button { withAnimation(X.easeOut) { to = i } } label: {
                            HStack {
                                Text(rc.name).font(.x(.body)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(rc.hasPrivateBalance ? "Private" : "Public only").font(.x(.value, .semibold)).foregroundStyle(i == to ? X.paper : (rc.hasPrivateBalance ? X.accent : X.ink))
                            }
                            .foregroundStyle(i == to ? X.paper : X.ink)
                            .padding(.horizontal, 16).frame(height: 44)
                            .background { if i == to { InkShape(radius: 18) } else { RaisedShape(radius: 18, small: true) } }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                PillRow(label: "Network", value: c?.network.name ?? "")
            }
        } info: { _ in Color.clear }
        .onAppear { kind = initialKind; symbol = c?.canGoPrivate(initialSymbol) == true ? initialSymbol : "SOL" }
        .onChange(of: kind) { _, k in amt = ""; if k == .send { symbol = "USDC" } }
    }
}
