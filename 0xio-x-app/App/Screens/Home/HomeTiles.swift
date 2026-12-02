import SwiftUI
import XKit

struct TileValue {
    var label: String
    var value: String
    var color: Color = X.ink
    var fraction: Double?
    var lit: Color = X.ink
    var ready = true
}

extension HomeTile {
    var detail: TileDetail? {
        switch self {
        case .mood: .mood
        case .stocks: .stocks
        case .vix: .vix
        case .volatility: .volatility
        case .breadth: .breadth
        case .funding, .openInterest, .longShort, .liquidations: .perps
        case .risk: .risk
        case .odds, .flow, .crowding: nil
        }
    }
}

@MainActor
enum TileValues {
    static func of(_ t: HomeTile, _ model: AppModel) -> TileValue {
        let m = model.market, g = model.signals, st = g.settings
        switch t {
        case .odds:
            let side: Side = st.oddsSide == .short ? .short : .long
            let r = g.asset(st.oddsAsset)?.result(leverage: st.oddsLeverage, side: side, thresholds: st.thresholds)
            let red = (r?.level ?? .lo) != .lo
            return TileValue(label: "Liq odds \(st.oddsAsset) \(st.oddsLeverage)x", value: r.map { OddsMath.percent($0.odds) } ?? " ", color: red ? X.down : X.ink,
                             fraction: (r?.odds ?? 0) * 2, lit: red ? X.down : X.ink, ready: r != nil)
        case .flow:
            let t = g.flow?.total(st.flowScope, st.flowWindow)
            return TileValue(label: "Net buy " + st.flowWindow.label, value: t.map(FlowMath.short) ?? " ", fraction: t.map { abs($0) / 200_000 } ?? 0, ready: t != nil)
        case .crowding:
            let k = st.crowdAssets.last ?? "SOL", c = g.crowding?.assets[k]
            return TileValue(label: "Leverage " + k, value: c.map { String($0.score) } ?? " ", fraction: Double(c?.score ?? 0) / 100, ready: c != nil)
        case .mood:
            let v = g.mood?.value
            return TileValue(label: t.name, value: v.map(String.init) ?? " ", fraction: Double(v ?? 0) / 100, ready: v != nil)
        case .stocks:
            return TileValue(label: t.name, value: "No reading", color: X.muted, fraction: 0)
        case .vix:
            let v = m.vix?.value.last
            return TileValue(label: t.name, value: v.map { String(format: "%.2f", $0) } ?? " ", fraction: (v ?? 0) / 50, ready: v != nil)
        case .volatility:
            let v = m.volatility?.value
            return TileValue(label: t.name, value: v.map { String(format: "%.1f%%", $0) } ?? " ", fraction: (v ?? 0) / 100, ready: v != nil)
        case .breadth:
            let b = Breadth.of(changes(model)), n = max(1, b.up + b.down)
            return TileValue(label: t.name, value: model.catalog == nil ? " " : "\(b.up) up \(b.down) down", fraction: Double(b.up) / Double(n), ready: model.catalog != nil)
        case .funding:
            let f = m.perps?.value.funding["BTC"]
            return TileValue(label: t.name + " BTC", value: f.map { String(format: "%.4f%%", $0 * 100) } ?? " ", fraction: abs(f ?? 0) * 100 / 0.03, ready: f != nil)
        case .openInterest:
            let p = m.perps?.value
            return TileValue(label: t.name, value: p.map { short($0.openInterest) } ?? " ", fraction: p?.openInterestChange.map { 0.5 + $0 * 5 } ?? 0.5, ready: p != nil)
        case .longShort:
            let p = m.perps?.value, r = p?.longShort
            return TileValue(label: t.name, value: r.map { String(format: "%.2f", $0) } ?? (p == nil ? " " : "None"), fraction: r.map { $0 / (1 + $0) } ?? 0, ready: p != nil)
        case .liquidations:
            let p = m.perps?.value, v = p?.liquidations
            return TileValue(label: t.name, value: v.map(short) ?? (p == nil ? " " : "None"), fraction: nil, ready: p != nil)
        case .risk:
            let r = model.catalog.map { RiskScore.of(model.portfolio, prices: model.prices, catalog: $0, lend: model.lendMarkets) }
            return TileValue(label: t.name, value: r.map { String($0.score) } ?? " ", color: X.accent, fraction: Double(r?.score ?? 0) / 100, lit: X.accent, ready: r != nil)
        }
    }

    static func changes(_ model: AppModel) -> [String: Double] {
        guard let c = model.catalog, let f = model.feed else { return [:] }
        return Dictionary(uniqueKeysWithValues: c.assets.map { ($0.symbol, f.change($0.symbol)) })
    }

    static func short(_ n: Double) -> String {
        n >= 1e9 ? "$" + String(format: "%.1fB", n / 1e9) : n >= 1e6 ? "$" + String(format: "%.1fM", n / 1e6) : n >= 1e3 ? "$" + String(format: "%.1fK", n / 1e3) : "$" + String(format: "%.0f", n)
    }
}

struct HomeTiles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let edit = model.homeEditing
        ReorderStack(ids: model.signals.settings.tiles, columns: 2, spacing: 10, enabled: edit, mode: .longPress, demoName: "tiles", commit: { o in model.signals.update { $0.tiles = o } }) { t, dragging, g in
            cell(t, edit, dragging, g)
        } footer: {
            if edit, !model.signals.settings.missing.isEmpty { addTile }
        }
        .sheet(item: $model.homeSettings) { t in
            TileSettingsSheet(tile: t)
                .presentationDetents([.height(t == .odds ? 300 : t == .flow ? 260 : 200)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(X.paper)
                .environment(model)
        }
    }

    func cell(_ t: HomeTile, _ edit: Bool, _ dragging: Bool, _ g: AnyGesture<Void>?) -> some View {
        let i = model.signals.settings.tiles.firstIndex(of: t) ?? 0
        return Group {
            if t == .mood {
                MoodTileCard(board: model.signals.mood, selected: edit && model.homeSettings == t)
            } else {
                TileCard(v: TileValues.of(t, model), selected: edit && model.homeSettings == t)
            }
        }
            .modifier(Jiggle(on: edit && !dragging, index: i))
            .overlay(alignment: .topLeading) {
                if edit && !dragging {
                    Button { withAnimation(DragFeel.spring) { model.signals.update { $0.remove(t) } } } label: {
                        Text("\u{2212}").font(.x(18, .bold)).foregroundStyle(.white).frame(width: 24, height: 24).background(X.muted, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -17, y: -17)
                    .accessibilityLabel("Remove " + t.name)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {
                if edit { if t.hasSettings { model.homeSettings = t } } else { model.homeDetail = t }
            }
            .gesture(g ?? AnyGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in withAnimation(X.easeOut) { model.homeEditing = true } }.map { _ in () }))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Edit") { model.homeEditing = true }
    }

    var addTile: some View {
        Menu {
            ForEach(model.signals.settings.missing) { t in
                Button(t.name) { withAnimation(DragFeel.spring) { model.signals.update { $0.add(t) } } }
            }
        } label: {
            VStack(spacing: 8) {
                Text("+").font(.x(18, .bold)).foregroundStyle(.white).frame(width: 24, height: 24).background(X.accent, in: Circle())
                Text("Add tile").font(.x(13, .semibold)).foregroundStyle(X.muted)
            }
            .frame(maxWidth: .infinity).frame(height: TileCard.height)
            .background(X.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

struct Jiggle: ViewModifier {
    let on: Bool
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        if on && !reduce {
            let phases: [Double] = [[-0.9, 0.9], [0.9, -0.9], [0, 0.9, -0.9]][index % 3]
            content.phaseAnimator(phases) { c, p in c.rotationEffect(.degrees(p)) } animation: { _ in .easeInOut(duration: 0.13) }
        } else {
            content
        }
    }
}

struct TileCard: View {
    static let height: CGFloat = 118
    let v: TileValue
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(v.label).font(.x(13, .semibold)).foregroundStyle(selected ? X.paper.opacity(0.7) : X.muted).lineLimit(1).truncationMode(.tail)
            ViewThatFits(in: .horizontal) {
                value(22)
                value(18)
            }
            .contentTransition(.numericText())
            Spacer(minLength: 0)
            if let f = v.fraction {
                Cells(fraction: f, count: 16, on: selected ? X.paper : v.lit, off: selected ? X.paper.opacity(0.25) : X.off, height: 8)
            } else {
                Color.clear.frame(height: 8)
            }
        }
        .opacity(v.ready ? 1 : 0.4)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background { if selected { InkShape(radius: 16) } else { RaisedShape(radius: 16, small: true) } }
        .accessibilityElement(children: .combine)
    }

    func value(_ size: CGFloat) -> some View {
        Text(v.value).font(.x(size, .heavy)).monospacedDigit().foregroundStyle(selected ? X.paper : v.color).lineLimit(1).fixedSize()
    }
}

struct SegPick<T: Hashable>: View {
    let items: [T]
    let selected: T
    let label: (T) -> String
    let pick: (T) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { i in
                Button { withAnimation(X.fade) { pick(i) } } label: {
                    Text(label(i)).font(.x(13, .semibold)).foregroundStyle(X.ink).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background { if i == selected { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white).shadow(color: .black.opacity(0.12), radius: 1.5, y: 1) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(X.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .sensoryFeedback(.selection, trigger: selected)
    }
}

struct StepPick: View {
    let value: String
    let step: (Int) -> Void
    var by = 1

    var body: some View {
        HStack(spacing: 2) {
            Button { step(-by) } label: { Text("−").font(.x(20, .semibold)).frame(width: 40, height: 28) }.buttonStyle(.plain).accessibilityLabel("Lower")
            Text(value).font(.x(15, .bold)).monospacedDigit().frame(minWidth: 44)
            Button { step(by) } label: { Text("+").font(.x(20, .semibold)).frame(width: 40, height: 28) }.buttonStyle(.plain).accessibilityLabel("Higher")
        }
        .foregroundStyle(X.ink)
        .padding(.horizontal, 2)
        .frame(height: 32)
        .background(X.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct AssetChips: View {
    let all: [String]
    let on: [String]
    let toggle: (String) -> Void
    var body: some View {
        HStack(spacing: 8) {
            ForEach(all, id: \.self) { k in
                let lit = on.contains(k)
                Button { withAnimation(X.fade) { toggle(k) } } label: {
                    Text(k).font(.x(15, .semibold)).foregroundStyle(lit ? X.paper : X.ink).padding(.horizontal, 14).frame(height: 32)
                        .background(lit ? X.ink : X.card, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(lit ? .isSelected : [])
            }
        }
    }
}

struct TileSettingsSheet: View {
    let tile: HomeTile
    @Environment(AppModel.self) private var model

    var body: some View {
        let st = model.signals.settings
        VStack(alignment: .leading, spacing: 12) {
            Text(tile.name).font(.x(20, .heavy)).frame(height: 26).padding(.top, 22)
            switch tile {
            case .odds:
                row("Asset") { SegPick(items: SignalChannel.assets.sortedSOLFirst, selected: st.oddsAsset, label: { $0 }) { v in model.signals.update { $0.oddsAsset = v } } }
                row("Leverage") { SegPick(items: OddsMath.widgetLeverages, selected: st.oddsLeverage, label: { "\($0)x" }) { v in model.signals.update { $0.oddsLeverage = v } } }
                row("Side") { SegPick(items: OddsSide.allCases, selected: st.oddsSide, label: \.label) { v in model.signals.update { $0.oddsSide = v } } }
            case .flow:
                row("Window") { SegPick(items: FlowWindow.allCases, selected: st.flowWindow, label: \.label) { v in model.signals.update { $0.flowWindow = v } } }
                row("Scope") { SegPick(items: FlowScope.allCases, selected: st.flowScope, label: \.short) { v in model.signals.update { $0.flowScope = v } } }
                HStack {
                    Text("Rows").font(.x(13, .semibold)).foregroundStyle(X.muted)
                    Spacer()
                    StepPick(value: String(st.flowRows)) { d in model.signals.update { $0.stepRows(d) } }
                }
            case .crowding:
                row("Assets") { AssetChips(all: SignalChannel.assets.sortedSOLFirst, on: st.crowdAssets) { k in model.signals.update { $0.toggleCrowd(k) } } }
            default:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    func row<C: View>(_ l: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l).font(.x(13, .semibold)).foregroundStyle(X.muted)
            c()
        }
    }
}

extension Array where Element == String {
    var sortedSOLFirst: [String] { sorted { $0 == "SOL" ? true : $1 == "SOL" ? false : $0 < $1 } }
}

struct SignalTileSheet: View {
    let tile: HomeTile
    @Environment(AppModel.self) private var model

    var body: some View {
        let g = model.signals, st = g.settings
        VStack(alignment: .leading, spacing: 12) {
            Text(tile.name).font(.x(22, .heavy)).frame(height: 28).padding(.top, 30)
            switch tile {
            case .odds:
                SegPick(items: SignalChannel.assets.sortedSOLFirst, selected: st.oddsAsset, label: { $0 }) { v in model.signals.update { $0.oddsAsset = v } }
                OddsTable(asset: st.oddsAsset, data: g.asset(st.oddsAsset), leverage: st.oddsLeverage, thresholds: st.thresholds)
            case .flow:
                FlowWidgetView(board: g.flow, window: st.flowWindow, scope: st.flowScope, rows: 8)
            case .crowding:
                CrowdingMediumView(assets: SignalChannel.assets.sortedSOLFirst, board: g.crowding)
            default:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }
}

struct OddsTable: View {
    let asset: String
    let data: OddsAsset?
    let leverage: Int
    let thresholds: OddsThresholds

    var body: some View {
        let levs = Array(Set(OddsMath.leverages + [leverage])).sorted()
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 36, height: 16)
                Text("Long").frame(maxWidth: .infinity, alignment: .leading)
                Text("Short").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.x(13, .semibold)).foregroundStyle(X.muted)
            ForEach(levs, id: \.self) { l in
                HStack(spacing: 8) {
                    Text("\(l)x").font(.x(14, .bold)).frame(width: 36, alignment: .leading)
                    box(l, .long)
                    box(l, .short)
                }
            }
            HStack(spacing: 10) {
                Text(asset).foregroundStyle(X.muted)
                Text(data.map { Format.price($0.price) } ?? " ").font(.x(14, .bold)).tickColor(data?.price ?? 0)
                Spacer(minLength: 6)
                Text("Per $1K a day").foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
                Text(data.map { SignalFormat.pays($0.fundingPerThousandDay(leverage: leverage, side: .long)) } ?? " ").font(.x(14, .bold)).fixedSize()
            }
            .font(.x(14)).monospacedDigit().lineLimit(1).frame(height: 20).padding(.top, 4)
            Text("CoinGecko").font(.x(12, .semibold)).foregroundStyle(X.muted)
        }
        .foregroundStyle(X.ink)
    }

    func box(_ l: Int, _ s: Side) -> some View {
        let r = data?.result(leverage: l, side: s, thresholds: thresholds), red = (r?.level ?? .lo) != .lo
        return HStack(spacing: 8) {
            Text(r.map { OddsMath.percent($0.odds) } ?? " ").font(.x(15, .bold)).monospacedDigit().foregroundStyle(red ? X.down : X.ink).fixedSize().frame(width: 52, alignment: .leading)
            Cells(fraction: (r?.odds ?? 0) * 2, count: 6, on: red ? X.down : X.ink, height: 6)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
        .background { if l == leverage { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(X.card) } }
    }
}

struct MoodTileCard: View {
    let board: MoodBoard?
    var selected = false
    @State private var shown: Double?
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let v = board?.value
        VStack(alignment: .leading, spacing: 6) {
            Text("Crypto mood").font(.x(13, .semibold)).foregroundStyle(selected ? X.paper.opacity(0.7) : X.muted).lineLimit(1)
            Spacer(minLength: 0)
            MoodArc(value: shown ?? Double(v ?? 0), dark: selected).frame(width: 76)
            MoodHead(value: v, size: 22, word: 13, dark: selected)
                .foregroundStyle(selected ? X.paper : X.ink)
        }
        .opacity(v == nil ? 0.4 : 1)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: TileCard.height)
        .background { if selected { InkShape(radius: 16) } else { RaisedShape(radius: 16, small: true) } }
        .accessibilityElement(children: .combine)
        .onChange(of: v, initial: true) { _, new in
            guard let new else { return }
            guard !reduce else { shown = Double(new); return }
            if shown == nil {
                shown = Double(board?.yesterday ?? new)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(MoodSpring.animation) { shown = Double(new) } }
            } else {
                withAnimation(MoodSpring.animation) { shown = Double(new) }
            }
        }
    }
}
