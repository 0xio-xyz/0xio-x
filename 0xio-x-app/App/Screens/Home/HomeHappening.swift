import SwiftUI
import XKit

extension AppModel {
    var happeningShown: Bool {
        let w = predict.world
        return scope?.network == "solana-mainnet" && w.source != nil && !w.blocked
    }
}

struct HomeHappening: View {
    @Environment(AppModel.self) private var model
    @State private var closing: [String] = []

    static let inkMuted = Color(hex: 0xA9A7A0)
    static let inkUp = Color(hex: 0x5FD39A)
    static let inkDown = Color(hex: 0xFF8A96)
    static let inkAccent = Color(hex: 0x8FA2FF)

    var open: Bool { model.tab == .home && model.pushes.isEmpty }

    var body: some View {
        let w = model.predict.world, now = Int64(model.now.timeIntervalSince1970)
        let empty = w.loaded && WorldHappening.liveMarkets(w.allEvents, now: now).isEmpty
        VStack(alignment: .leading, spacing: 0) {
            if !w.loaded {
                heroShell
                label
                card { ForEach(0..<3, id: \.self) { _ in shellRow } }
            } else if empty {
                Text("No live markets").font(.x(.body, .medium)).foregroundStyle(X.muted)
                    .frame(maxWidth: .infinity).frame(height: 188).raised(16, small: true)
            } else {
                ZStack {
                    if let h = w.lead.hero, let m = w.listed(h) { hero(m).id(h).transition(.opacity) } else { heroShell }
                }
                .frame(height: 188)
                .animation(X.fade, value: w.lead.hero)
                label
                card {
                    ForEach(closing.prefix(3), id: \.self) { t in if let m = w.listed(t) { row(m) } }
                    ForEach(0..<max(0, 3 - closing.prefix(3).filter { w.listed($0) != nil }.count), id: \.self) { _ in shellRow }
                }
            }
        }
        .opacity(w.unreachable && w.loaded ? 0.45 : 1)
        .animation(X.fade, value: w.unreachable)
        .task(id: TaskKey(open: open, scope: model.scope, loaded: w.loaded)) { await run() }
    }

    struct TaskKey: Equatable { let open: Bool; let scope: Scope?; let loaded: Bool }

    func freeze() {
        let w = model.predict.world, now = Int64(Date().timeIntervalSince1970)
        closing = WorldHappening.closing(w.allEvents, excluding: w.lead.hero, now: now)
    }

    func run() async {
        guard open, model.predict.world.loaded else { model.predict.world.watchLive("home", []); return }
        defer { model.predict.world.watchLive("home", []) }
        let w = model.predict.world
        if Date().timeIntervalSince(w.refreshedAt) > 600 { await w.refresh() }
        var first = true
        while !Task.isCancelled {
            let now = Int64(Date().timeIntervalSince1970)
            var c = WorldHappening.candidates(w.allEvents, now: now)
            if let h = w.lead.hero, !c.contains(h) { c.append(h) }
            await w.pulse(c, watch: closing)
            if first || closing.isEmpty { freeze(); first = false }
            w.watchLive("home", Set(closing + [w.lead.hero].compactMap { $0 }))
            try? await Task.sleep(for: .seconds(20))
        }
    }

    var label: some View {
        Text("Closing soon").font(.x(.caption)).foregroundStyle(X.muted)
            .padding(.leading, 4).padding(.bottom, 6).frame(height: 30, alignment: .bottom)
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .background(RaisedShape(radius: 16, small: true))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    func hero(_ m: WorldMarket) -> some View {
        let w = model.predict.world, e = w.event(m.eventTicker), yes = w.yes(m)
        let move = WorldHappening.move(now: yes, hourAgo: w.hourAgo[m.ticker]), trades = w.tradesServed == true ? w.trades[m.ticker] : nil
        return Button { model.openWorldMarket(m.ticker) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    WorldCover(url: w.image(m.imageUrl ?? e?.imageUrl), seed: m.ticker, radius: 7).frame(width: 28, height: 28)
                    Text((e?.topic ?? .other).rawValue).font(.x(.value)).foregroundStyle(Self.inkMuted).lineLimit(1)
                    Spacer(minLength: 8)
                    HappeningClock(close: m.closeTime, ink: true)
                }
                .frame(height: 28)
                Spacer(minLength: 0)
                Text(e.map { $0.title != m.label && !$0.title.isEmpty ? $0.title + ": " + m.label : m.label } ?? m.label)
                    .font(.x(.title)).lineLimit(1).truncationMode(.tail).frame(height: 24)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Rolling(text: yes.map(PredictText.percent) ?? "", font: .x(.display, .semibold), color: X.paper, tick: yes, onInk: true).fixedSize()
                    Text("YES").font(.x(.caption, .semibold)).foregroundStyle(Self.inkUp)
                    Spacer(minLength: 8)
                    if let move {
                        Text("1h").font(.x(.value)).foregroundStyle(Self.inkMuted)
                        Rolling(text: WorldHappening.moveText(move), font: .x(.value, .semibold), color: move > 0 ? Self.inkUp : move < 0 ? Self.inkDown : X.paper).fixedSize()
                    }
                }
                .frame(height: 32)
                Spacer(minLength: 0)
                SplitBar(yes: yes ?? 0.5)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if let trades {
                        Text("Trades 5m").foregroundStyle(Self.inkMuted)
                        Rolling(text: "\(trades)", font: .x(.value, .semibold), color: X.paper).fixedSize()
                    }
                    Spacer(minLength: 8)
                    Text("Vol 24h").foregroundStyle(Self.inkMuted)
                    Text(WorldHappening.volume(e?.volume24h)).fixedSize()
                }
                .font(.x(.value, .semibold)).lineLimit(1)
                .frame(height: 18)
            }
            .foregroundStyle(X.paper)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 188)
            .background(InkShape(radius: 20))
        }
        .pressable(0.98)
    }

    func row(_ m: WorldMarket) -> some View {
        let w = model.predict.world, e = w.event(m.eventTicker), yes = w.yes(m)
        return Button { model.openWorldMarket(m.ticker) } label: {
            HStack(spacing: 10) {
                WorldCover(url: w.image(m.imageUrl ?? e?.imageUrl), seed: m.ticker, radius: 7).frame(width: 24, height: 24)
                Text(e.map { $0.title != m.label && !$0.title.isEmpty ? $0.title + ": " + m.label : m.label } ?? m.label)
                    .font(.x(.body)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                Rolling(text: yes.map(PredictText.percent) ?? "", font: .x(.body), tick: yes).fixedSize().frame(width: 44, alignment: .trailing)
                HappeningClock(close: m.closeTime, ink: false).frame(width: 60, alignment: .trailing)
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 12).frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }

    var heroShell: some View {
        VStack(alignment: .leading, spacing: 0) {
            DotSkeleton(width: 90).frame(height: 28)
            Spacer(minLength: 0)
            DotSkeleton(width: 200).frame(height: 24)
            Spacer(minLength: 0)
            DotSkeleton(width: 70).frame(height: 32)
            Spacer(minLength: 0)
            DotSkeleton(width: 260)
            Spacer(minLength: 0)
            DotSkeleton(width: 220).frame(height: 18)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 188)
        .clipped()
        .background(WellShape(radius: 20))
    }

    var shellRow: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(X.well).frame(width: 24, height: 24)
            DotSkeleton(width: 150).frame(maxWidth: .infinity, alignment: .leading)
            DotSkeleton(width: 40)
        }
        .padding(.horizontal, 12).frame(height: 44)
    }
}

struct HappeningClock: View {
    let close: Int64?
    let ink: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = (close ?? 0) - Int64(ctx.date.timeIntervalSince1970), soon = left < 60
            Text(close.map { WorldHappening.countdown(left, close: $0) } ?? "")
                .font(.x(.value, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(soon ? (ink ? HomeHappening.inkAccent : X.accent) : ink ? X.paper : X.muted)
        }
    }
}

struct SplitBar: View {
    let yes: Double
    var body: some View {
        GeometryReader { g in
            let w = max(0, g.size.width - 2), y = min(1, max(0, yes))
            HStack(spacing: 2) {
                Capsule().fill(X.upDot).frame(width: w * y)
                Capsule().fill(X.downDot).frame(width: w * (1 - y))
            }
            .animation(X.easeOut, value: y)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
