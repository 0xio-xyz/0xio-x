import SwiftUI
import XKit

struct SignalAlerts: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let g = model.signals, st = g.settings
        let lead = st.follows.first ?? OddsFollow(asset: "SOL", leverage: 20, side: .long)
        let r = g.result(lead)
        VStack(spacing: 10) {
            IslandPreview(follow: lead, result: r).padding(.vertical, 4)
            card {
                Text("Leverage odds").font(.x(17, .bold)).frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
                WrapLayout(spacing: 6) {
                    ForEach(st.follows) { f in
                        Button { withAnimation(X.fade) { model.signals.update { $0.unfollow(f) } } } label: {
                            HStack(spacing: 6) {
                                CoinIcon(symbol: f.asset, size: 18)
                                Text(f.label).font(.x(14, .semibold))
                                Text("−").font(.x(14, .bold)).opacity(0.7)
                            }
                            .foregroundStyle(X.paper).padding(.horizontal, 10).frame(height: 32).background(X.ink, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop following " + f.label)
                    }
                    if st.follows.count < SignalSettings.maxFollows { followMenu(st) }
                }
                Rail(odds: r?.odds, red: st.redNumber, island: st.redIsland)
                HStack {
                    Text("Red number").font(.x(15)).foregroundStyle(X.muted)
                    Spacer()
                    StepPick(value: "\(st.redNumber)%", step: { d in model.signals.update { $0.stepRed(d) } }, by: 5)
                }
                HStack {
                    Text("Red island").font(.x(15)).foregroundStyle(X.muted)
                    Spacer()
                    StepPick(value: "\(st.redIsland)%", step: { d in model.signals.update { $0.stepIsland(d) } }, by: 5)
                }
            }
            card {
                Toggle(isOn: Binding(get: { st.spikeAlerts }, set: { v in withAnimation(X.fade) { model.signals.update { $0.spikeAlerts = v } } })) {
                    Text("Money flow spikes").font(.x(17, .bold))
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
                    Text("Crowding flips").font(.x(17, .bold))
                }
                .tint(X.accent)
                .frame(minHeight: 31)
            }
        }
        .foregroundStyle(X.ink)
    }

    func followMenu(_ st: SignalSettings) -> some View {
        Menu {
            ForEach(SignalChannel.assets.sortedSOLFirst, id: \.self) { a in
                Menu(a) {
                    ForEach(SignalSettings.followable.filter { $0.asset == a && !st.follows.contains($0) }) { f in
                        Button("\(f.leverage)x \(f.side.rawValue)") { withAnimation(X.fade) { model.signals.update { $0.follow(f) } } }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("+").font(.x(14, .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(X.accent, in: Circle())
                Text("Follow").font(.x(14, .semibold)).foregroundStyle(X.ink)
            }
            .padding(.horizontal, 10).frame(height: 32).background(X.card, in: Capsule())
        }
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { c() }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raised(16, small: true)
    }
}

struct IslandPreview: View {
    let follow: OddsFollow
    let result: OddsResult?
    var body: some View {
        let lv = result?.level ?? .lo, odds = result?.odds ?? 0
        HStack {
            HStack(spacing: 6) {
                CoinIcon(symbol: follow.asset, size: 22)
                Text("\(follow.leverage)x \(follow.side.rawValue)").font(.x(15, .bold)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Cells(fraction: odds * 2, count: 6, on: lv.lit, off: lv.unlit, height: 10).frame(width: 44)
                Text(result.map { OddsMath.percent($0.odds) } ?? " ").font(.x(15, .bold)).monospacedDigit().foregroundStyle(lv == .hi ? .white : lv.number).fixedSize()
            }
        }
        .padding(.leading, 8).padding(.trailing, 12)
        .frame(width: 236, height: 37)
        .background(lv == .hi ? S.red : .black, in: Capsule())
        .animation(X.fade, value: lv)
        .accessibilityElement(children: .combine)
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

struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0 && x + z.width > w { y += row + spacing; x = 0; row = 0 }
            x += z.width + spacing
            row = max(row, z.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, w), height: y + row)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > b.minX && x + z.width > b.maxX { y += row + spacing; x = b.minX; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing
            row = max(row, z.height)
        }
    }
}
