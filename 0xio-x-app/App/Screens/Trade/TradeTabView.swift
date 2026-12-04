import SwiftUI
import XKit

struct TradeTabView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let all = model.catalog?.assets ?? []
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let hits = all.filter { q.isEmpty || $0.symbol.lowercased().contains(q) || $0.name.lowercased().contains(q) }
        let movers = all.sorted { abs(model.feed?.change($0.symbol) ?? 0) > abs(model.feed?.change($1.symbol) ?? 0) }.prefix(3)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        XIcon(name: .search, size: 18, color: X.muted)
                        TextField("", text: $query, prompt: Text("Search").foregroundStyle(X.muted))
                            .font(.x(.body, .regular)).focused($searching).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .well(22)
                    if searching || !q.isEmpty {
                        Button("Done") { query = ""; searching = false }.font(.x(.body, .medium)).foregroundStyle(X.accent)
                    } else if model.practice {
                        ModeSwitch()
                    }
                }
                .frame(height: 44)
                .padding(.top, 12)
                .padding(.bottom, 12)
                if q.isEmpty {
                    VolumeCard()
                    SectionTitle(title: "Movers")
                    HStack(spacing: 8) { ForEach(Array(movers)) { MoverTile(asset: $0) } }
                    SectionTitle(title: "Watchlist")
                    let wl = model.watchlist.compactMap { model.catalog?.asset($0) }
                    if wl.isEmpty { Text("Nothing here yet").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 44) }
                    ForEach(wl) { MarketRow(asset: $0) }
                    SectionTitle(title: "Stocks")
                    ForEach(all.filter { $0.kind == .stock }) { MarketRow(asset: $0) }
                    SectionTitle(title: "Crypto")
                    ForEach(all.filter { $0.kind == .crypto }) { MarketRow(asset: $0) }
                } else {
                    if hits.isEmpty { Text("No match").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 44) }
                    ForEach(hits) { MarketRow(asset: $0) }
                }
                if q.isEmpty || !hits.isEmpty { DataCredit().padding(.top, 12).padding(.bottom, 4) }
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(X.paper)
    }
}

struct ModeSwitch: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 2) {
            Button {} label: {
                PracticeMark(size: 18, color: X.paper).frame(width: 40, height: 30).background(InkShape(radius: 15))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Practice mode, not real money")
            Button {} label: {
                RoundedRectangle(cornerRadius: 5).fill(X.dim).frame(width: 16, height: 16).frame(width: 40, height: 30)
            }
            .buttonStyle(.plain)
            .disabled(true)
            .accessibilityLabel("Real money, not open yet")
        }
        .padding(3)
        .well(18)
    }
}

struct VolumeCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let total = MarketVolume.total(model.livePrices?.quotes ?? [:], symbols: model.catalog?.assets.map(\.symbol) ?? [])
        HStack {
            Text("24h volume").font(.x(.body))
            Spacer()
            Rolling(text: total.map(Format.usdShort) ?? " ", font: .x(.body))
        }
        .frame(height: 24)
        .padding(16)
        .raised(X.r1)
    }
}

struct MoverTile: View {
    let asset: Asset
    @Environment(AppModel.self) private var model
    var body: some View {
        let ch = model.feed?.change(asset.symbol) ?? 0
        Button { model.choose(asset.symbol) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) { CoinIcon(symbol: asset.symbol, size: 28); Text(asset.symbol).font(.x(.value, .semibold)).lineLimit(1) }
                Rolling(text: Format.price(model.prices[asset.symbol]), font: .x(.body), tick: model.prices[asset.symbol]).minimumScaleFactor(0.7)
                Rolling(text: Format.percent(ch), font: .x(.value), color: ch >= 0 ? X.up : X.down)
                DotColumnsView(series: model.feed?.series[asset.symbol] ?? [], rows: 4, lit: ch >= 0 ? .up : .down, cellW: 4, cellH: 4, gapX: 2, gapY: 2).padding(.top, 4)
            }
            .foregroundStyle(X.ink)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(DepthPress(radius: 20, small: false))
    }
}

struct MarketRow: View {
    let asset: Asset
    @Environment(AppModel.self) private var model

    var body: some View {
        let ch = model.feed?.change(asset.symbol) ?? 0, up = ch >= 0
        let on = model.watchlist.contains(asset.symbol)
        HStack(spacing: 4) {
            Button { model.choose(asset.symbol) } label: {
                HStack(spacing: 12) {
                    CoinIcon(symbol: asset.symbol, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asset.symbol).font(.x(.title)).lineLimit(1)
                        Text(asset.name).font(.x(.value)).foregroundStyle(X.muted).lineLimit(1)
                    }
                    .frame(minWidth: 56, alignment: .leading)
                    .layoutPriority(1)
                    Spacer(minLength: 4)
                    DotColumnsView(series: model.feed?.series[asset.symbol] ?? [], rows: 4, lit: up ? .up : .down, cellW: 6, cellH: 4, gapX: 2, gapY: 2)
                        .frame(maxWidth: 94)
                    VStack(alignment: .trailing, spacing: 2) {
                        Rolling(text: Format.price(model.prices[asset.symbol]), font: .x(.title), tick: model.prices[asset.symbol])
                        Rolling(text: Format.percent(ch), font: .x(.value), color: up ? X.up : X.down)
                    }
                    .frame(minWidth: 92, alignment: .trailing)
                    .fixedSize()
                }
                .foregroundStyle(X.ink)
                .frame(height: 66)
            }
            .pressable()
            Button { withAnimation(X.press) { model.toggleWatch(asset.symbol) } } label: {
                XIcon(name: on ? .staron : .star, size: 18, color: on ? X.ink : X.dim).frame(width: 36, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Remove from watchlist" : "Add to watchlist")
            .sensoryFeedback(.selection, trigger: on)
        }
    }
}

struct ChooserSheet: View {
    let symbol: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let ch = model.feed?.change(symbol) ?? 0
        let reserve = model.lend.reserve(symbol), apy = reserve?.supplyAPY
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                CoinIcon(symbol: symbol, size: 40)
                Text(symbol).font(.x(.title)).frame(maxWidth: .infinity, alignment: .leading)
                Rolling(text: Format.price(model.prices[symbol]), font: .x(.title), tick: model.prices[symbol])
            }
            .padding(.top, 24)
            HStack(spacing: 10) {
                Button {
                    model.sheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openPerp(symbol) }
                } label: {
                    card(icon: .markets, title: "Trade", value: Format.percent(ch), valueColor: ch >= 0 ? Color(hex: 0x3CCF86) : Color(hex: 0xFF6B7C), dark: true)
                }
                .buttonStyle(DepthPress(radius: 26, ink: true))
                Button {
                    model.sheet = nil
                    model.tab = .lend
                    model.pushes = []
                    if let k = reserve?.id { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openLendMarket(k) } }
                } label: {
                    card(icon: .lend, title: "Lend", value: apy.map(Format.rate) ?? " ", valueColor: X.ink, dark: false, off: reserve == nil)
                        .background { if reserve == nil { WellShape(radius: 26) } }
                }
                .buttonStyle(DepthPress(radius: 26, small: false, flat: reserve == nil))
                .disabled(reserve == nil)
            }
            .padding(.top, 18)
            Spacer()
        }
        .padding(.horizontal, 20)
    }

    func card(icon: IconName, title: String, value: String, valueColor: Color, dark: Bool, off: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                XIcon(name: icon, size: 28, color: dark ? X.paper : off ? X.muted : X.ink)
                Spacer()
                if dark && model.practice { PracticeMark(size: 18, color: X.paper) }
            }
            Spacer()
            Text(title).font(.x(.display)).tracking(-0.5)
            Text(value).font(.x(.title)).foregroundStyle(valueColor).monospacedDigit().frame(height: 28)
        }
        .foregroundStyle(dark ? X.paper : off ? X.muted : X.ink)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 156)
    }
}
