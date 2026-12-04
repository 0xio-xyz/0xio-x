import SwiftUI
import XKit

struct SignalAlerts: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let g = model.signals, st = g.settings
        let r = g.result(st.island.odds)
        VStack(alignment: .leading, spacing: 10) {
            Text("Island").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 20).padding(.horizontal, 4)
            IslandSetting()
            card {
                Text("Leverage odds").font(.x(.title)).frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
                Rail(odds: r?.odds, red: st.redNumber, island: st.redIsland)
                HStack {
                    Text("Red number").font(.x(.body, .regular)).foregroundStyle(X.muted)
                    Spacer()
                    StepPick(value: "\(st.redNumber)%", step: { d in model.signals.update { $0.stepRed(d) } }, by: 5)
                }
                HStack {
                    Text("Red island").font(.x(.body, .regular)).foregroundStyle(X.muted)
                    Spacer()
                    StepPick(value: "\(st.redIsland)%", step: { d in model.signals.update { $0.stepIsland(d) } }, by: 5)
                }
            }
            .padding(.top, 12)
            card {
                Toggle(isOn: Binding(get: { st.spikeAlerts }, set: { v in withAnimation(X.fade) { model.signals.update { $0.spikeAlerts = v } } })) {
                    Text("Money flow spikes").font(.x(.title))
                }
                .tint(X.accent)
                .frame(minHeight: 31)
                SegPick(items: FlowMath.spikeChoices, selected: st.spikeUSD, label: { "$\($0 / 1000)K" }) { v in model.signals.update { $0.spikeUSD = v } }
                    .opacity(st.spikeAlerts ? 1 : 0)
                    .allowsHitTesting(st.spikeAlerts)
                    .accessibilityHidden(!st.spikeAlerts)
            }
            card {
                Toggle(isOn: Binding(get: { st.flipAlerts }, set: { v in withAnimation(X.fade) { model.signals.update { $0.flipAlerts = v } } })) {
                    Text("Crowding flips").font(.x(.title))
                }
                .tint(X.accent)
                .frame(minHeight: 31)
            }
        }
        .foregroundStyle(X.ink)
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { c() }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raised(16, small: true)
    }
}

struct IslandFace {
    var lead: String = ""
    var arc: Double?
    var value: String = ""
    var up = false
    var title: String = ""
    var line: String = ""
}

struct IslandSetting: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    static let morph = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.32)

    var body: some View {
        let c = model.signals.settings.island, position = model.liveRisk
        let face = position.map(positionFace) ?? self.face(c.kind)
        let empty = position == nil && c.kind == .off
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button { withAnimation(Self.morph) { open.toggle() } } label: {
                    IslandPill(face: face, off: empty, expanded: open && !empty)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10).padding(.horizontal, 10)
                        .background(LinearGradient(colors: [Color(hex: 0x3A3D44), Color(hex: 0x23252A)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(height: 112)
                .accessibilityLabel(empty ? "Island off" : face.title)
                .accessibilityHint("Shows the expanded island")
                Text(position == nil ? " " : "Your open position shows until it closes")
                    .font(.x(.value)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity).frame(height: 20).padding(.top, 8)
                ScrollView(.horizontal) { options(c).padding(.horizontal, 2) }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: 36).padding(.top, 6)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
            .raised(20)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(IslandKind.allCases) { k in strip(k, on: k == c.kind).id(k) }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -20)
                .onAppear { proxy.scrollTo(c.kind) }
                .onChange(of: c.kind) { _, k in withAnimation(X.easeOut) { proxy.scrollTo(k) } }
            }
            .padding(.top, 6)
        }
        .sensoryFeedback(.selection, trigger: c)
    }

    @ViewBuilder func options(_ c: IslandChoice) -> some View {
        let set: (@escaping (inout IslandChoice) -> Void) -> Void = { f in withAnimation(X.fade) { model.signals.update { f(&$0.island) } } }
        HStack(spacing: 6) {
            switch c.kind {
            case .odds:
                SheetChips(items: SignalChannel.assets, selected: c.odds.asset, label: { $0 }) { v in set { $0.odds = OddsFollow(asset: v, leverage: $0.odds.leverage, side: $0.odds.side) } }
                Color.clear.frame(width: 6)
                SheetChips(items: OddsMath.leverages, selected: c.odds.leverage, label: { "\($0)x" }) { v in set { $0.odds = OddsFollow(asset: $0.odds.asset, leverage: v, side: $0.odds.side) } }
                Color.clear.frame(width: 6)
                SheetChips(items: [Side.long, .short], selected: c.odds.side, label: { $0.rawValue.capitalized }) { v in set { $0.odds = OddsFollow(asset: $0.odds.asset, leverage: $0.odds.leverage, side: v) } }
            case .flow:
                SheetChips(items: FlowWindow.allCases, selected: c.flowWindow, label: \.label) { v in set { $0.flowWindow = v } }
                Color.clear.frame(width: 6)
                SheetChips(items: IslandChoice.flowScopes, selected: c.flowScope, label: { $0 == .all ? $0.label : $0.short }) { v in set { $0.flowScope = v } }
            case .crowding:
                SheetChips(items: SignalChannel.assets, selected: c.crowdAsset, label: { $0 }) { v in set { $0.crowdAsset = v } }
            default:
                Color.clear.frame(width: 1, height: 32)
            }
        }
        .frame(height: 36)
    }

    func strip(_ k: IslandKind, on: Bool) -> some View {
        Button { withAnimation(X.fade) { model.signals.update { $0.island.kind = k } } } label: {
            VStack(spacing: 10) {
                IslandPill(face: face(k), off: k == .off, mini: true)
                    .overlay { if on { Capsule().strokeBorder(Color(hex: 0x3A3A3A), lineWidth: 1) } }
                Text(k.name).font(.x(.value)).foregroundStyle(on ? X.paper : X.ink).lineLimit(1)
            }
            .frame(width: 150, height: 96)
            .background { if on { InkShape(radius: 18) } else { RaisedShape(radius: 18, small: true) } }
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(RowPress())
        .accessibilityLabel(k.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func face(_ k: IslandKind) -> IslandFace {
        let g = model.signals, c = g.settings.island
        switch k {
        case .off:
            return IslandFace()
        case .odds:
            let f = c.odds, r = g.result(f), v = r.map { OddsMath.percent($0.odds) } ?? " "
            return IslandFace(lead: "\(f.asset) \(f.leverage)x", value: v, title: v + " chance \(f.asset) \(f.leverage)x \(f.side.rawValue) is liquidated", line: "Next 24h from recent price swings")
        case .flow:
            guard let b = g.flow else { return IslandFace(lead: "Flow", value: " ") }
            let s = ReadingState.flow(b, window: c.flowWindow, scope: c.flowScope)
            return IslandFace(lead: "Flow", value: s.value, up: !s.down, title: s.title, line: s.line)
        case .crowding:
            let x = g.crowding?.assets[c.crowdAsset]
            return IslandFace(lead: c.crowdAsset, value: x.map { String($0.score) } ?? " ", title: c.crowdAsset + " is " + (x?.label.lowercased() ?? ""), line: "Leverage score \(x?.score ?? 0) of 100")
        case .mood:
            let s = g.mood.flatMap(ReadingState.mood)
            return IslandFace(arc: s?.score ?? 0, value: s?.value ?? " ", title: s?.title ?? "", line: s?.line ?? "")
        case .stocks:
            let s = model.stocksMood.map { ReadingState.stocks($0, asOf: 0) }
            return IslandFace(arc: s?.score ?? 0, value: s?.value ?? " ", title: s?.title ?? "", line: s?.line ?? "")
        }
    }

    func positionFace(_ p: (Position, LiveRisk)) -> IslandFace {
        let (pos, r) = p, pnl = PerpMath.pnl(side: pos.side, size: pos.size, entry: pos.entry, mark: r.mark)
        let lev = Format.leverageShort((pos.leverage * 10).rounded() / 10), v = (pnl < 0 ? "-$" : "+$") + Format.group(abs(pnl), digits: 0)
        return IslandFace(lead: pos.symbol + " " + lev, value: v, up: pnl >= 0, title: "\(pos.symbol) \(lev) \(pos.side.rawValue), \(Format.signedUSD(pnl))",
                          line: "Liquidation \(Format.price(r.liquidation)), \(LiveRisk.percent(r.distance)) away")
    }
}

struct IslandPill: View {
    let face: IslandFace
    var off = false
    var mini = false
    var expanded = false

    var body: some View {
        let w: CGFloat = mini ? (off ? 70 : 126) : expanded ? 340 : off ? 126 : 236, h: CGFloat = mini ? 30 : expanded ? 92 : 37
        ZStack {
            if !mini {
                Circle().fill(Color(hex: 0x0B0D14)).overlay(Circle().strokeBorder(Color(hex: 0x11131A), lineWidth: 3)).frame(width: 19, height: 19)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(x: w / 2 + 34, y: 9)
            }
            if expanded {
                VStack(spacing: 4) {
                    Text(face.title).font(.x(.body)).foregroundStyle(.white)
                    Text(face.line).font(.x(.value, .regular)).foregroundStyle(Color(hex: 0xBDBDBD))
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 16).padding(.top, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            } else if !off {
                HStack(spacing: 6) {
                    if let a = face.arc { MoodArc(value: a, dots: 11, dot: 11, dark: true).frame(width: mini ? 22 : 26) }
                    else { Text(face.lead).font(.x(mini ? .caption : .value)).lineLimit(1).fixedSize() }
                    Spacer(minLength: 4)
                    Text(face.value).font(.x(mini ? .caption : .value)).monospacedDigit().foregroundStyle(face.up ? Color(hex: 0x5FD39A) : Color(hex: 0xF5F5F5)).lineLimit(1).fixedSize()
                }
                .foregroundStyle(Color(hex: 0xF5F5F5))
                .padding(.leading, mini ? 9 : 12).padding(.trailing, mini ? 10 : 14)
                .transition(.opacity)
            }
        }
        .frame(width: w, height: h)
        .background(.black, in: RoundedRectangle(cornerRadius: expanded ? 32 : h / 2, style: .continuous))
    }
}

struct Rail: View {
    let odds: Double?
    let red: Int
    let island: Int
    var body: some View {
        let n = 25, mx = 50.0, cur = (odds ?? -1) * 100
        HStack(spacing: 2) {
            ForEach(0..<n, id: \.self) { i in
                let v = Double(i + 1) * mx / Double(n)
                RoundedRectangle(cornerRadius: 2)
                    .fill(abs(v - cur) <= mx / Double(n) / 2 ? X.ink : v >= Double(island) ? X.down : v >= Double(red) ? Color(hex: 0xE7A3AD) : X.off)
                    .frame(height: 10)
            }
        }
        .animation(X.fade, value: red)
        .animation(X.fade, value: island)
        .accessibilityHidden(true)
    }
}
