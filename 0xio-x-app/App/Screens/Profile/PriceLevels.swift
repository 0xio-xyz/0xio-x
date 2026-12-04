import SwiftUI
import XKit

struct PriceLevels: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let levels = model.alerts.settings.prices
        let free = (model.catalog?.assets.map(\.symbol) ?? []).filter { s in !levels.contains { $0.symbol == s } && model.prices[s] > 0 }
        VStack(spacing: 8) {
            ForEach(levels) { l in PriceLevelRow(level: l) }
            if levels.count < PriceLevel.most, !free.isEmpty {
                Menu {
                    ForEach(free, id: \.self) { s in
                        Button(s) { withAnimation(X.fade) { model.alerts.update { $0.prices.append(PriceLevel(symbol: s)) } } }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text("Add asset").font(.x(.body, .medium)).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(X.ink)
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(WellShape(radius: 18))
                    .contentShape(RoundedRectangle(cornerRadius: 18))
                }
            }
        }
    }
}

struct PriceLevelRow: View {
    let level: PriceLevel
    @Environment(AppModel.self) private var model
    @State private var above = ""
    @State private var below = ""
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 8) {
            CoinIcon(symbol: level.symbol, size: 24)
            Text(level.symbol).font(.x(.body, .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            field("Above", $above)
            field("Below", $below)
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: 44)
        .background(RaisedShape(radius: 18, small: true))
        .onAppear {
            above = level.above.map(Self.text) ?? ""
            below = level.below.map(Self.text) ?? ""
        }
        .onChange(of: focus) { _, f in if !f { commit() } }
        .onSubmit(commit)
    }

    static func text(_ v: Double) -> String { Format.group(v, digits: Format.priceDigits(v)).replacingOccurrences(of: ",", with: "") }

    func field(_ label: String, _ t: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.x(.caption)).foregroundStyle(X.muted).fixedSize()
            TextField("", text: t, prompt: Text(Self.text(model.prices[level.symbol])).foregroundStyle(X.dim))
                .font(.x(.value)).monospacedDigit().keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .focused($focus)
        }
        .padding(.horizontal, 8)
        .frame(width: 108, height: 32)
        .background(WellShape(radius: 10))
        .accessibilityLabel(label + " price for " + level.symbol)
    }

    func commit() {
        let a = Double(above.replacingOccurrences(of: ",", with: ".")), b = Double(below.replacingOccurrences(of: ",", with: "."))
        let next = PriceLevel(symbol: level.symbol, above: a.flatMap { $0 > 0 ? $0 : nil }, below: b.flatMap { $0 > 0 ? $0 : nil })
        model.alerts.update { s in
            guard let i = s.prices.firstIndex(where: { $0.symbol == level.symbol }) else { return }
            if next.above == nil && next.below == nil { s.prices.remove(at: i) } else if next.valid { s.prices[i] = next }
        }
        if !next.valid { above = level.above.map(Self.text) ?? ""; below = level.below.map(Self.text) ?? "" }
    }
}
