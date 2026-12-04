import ActivityKit
import SwiftUI
import WidgetKit
import XKit

struct PredictActivityLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PredictActivity.self) { ctx in
            PredictLock(s: ctx.state, market: ctx.attributes.market)
                .activityBackgroundTint(T.dark)
                .activitySystemActionForegroundColor(L.paper)
                .widgetURL(PredictLink.url(ctx.attributes.market, ctx.state))
        } dynamicIsland: { ctx in
            let s = ctx.state, m = ctx.attributes.market
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { PredictExpanded(s: s, market: m) }
            } compactLeading: {
                CoverArt(seed: m, width: 22, height: 22, radius: 6)
            } compactTrailing: {
                PredictCompactTrailing(s: s)
            } minimal: {
                CoverArt(seed: m, width: 24, height: 24, round: true)
            }
            .widgetURL(PredictLink.url(m, s))
            .keylineTint(s.phase == .won ? T.up : T.value)
        }
    }
}

enum PredictLink {
    static func url(_ market: String, _ s: PredictLiveState) -> URL { T.url("predict", s.phase == .won ? "claim/" + market : market) }
}

struct Countdown: View {
    let end: Int64
    var short = false
    var body: some View {
        let e = Date(timeIntervalSince1970: TimeInterval(end)), left = Int64(e.timeIntervalSinceNow)
        if short && left >= 3600 {
            Text(PredictName.countdown(left)).monospacedDigit()
        } else if left > 0 {
            Text(timerInterval: Date()...e, countsDown: true, showsHours: true).monospacedDigit()
        } else {
            Text(PredictName.countdown(0)).monospacedDigit()
        }
    }
}

struct PredictCompactTrailing: View {
    let s: PredictLiveState
    var body: some View {
        switch s.phase {
        case .won: Pill(text: Format.usd(s.claim), fill: T.green, ink: L.paper)
        case .lost: Text((s.winner ?? .no).label + " won").font(.system(size: 14, weight: .bold)).foregroundStyle(T.label).lineLimit(1).fixedSize()
        case .waiting: Text("Waiting").font(.system(size: 14, weight: .bold)).foregroundStyle(T.label).lineLimit(1).fixedSize()
        case .open: Countdown(end: s.endTS, short: true).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1).fixedSize()
        }
    }
}

struct Stamp: View {
    let text: String
    var green = true
    var body: some View {
        Text(text).font(.system(size: 13, weight: .heavy)).foregroundStyle(L.paper).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 28).background(green ? T.green : Color.black.opacity(0.55), in: Capsule())
    }
}

struct PredictExpanded: View {
    let s: PredictLiveState
    let market: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CoverArt(seed: market, width: 22, height: 22, radius: 6)
                Text(s.short).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
                Spacer(minLength: 8)
                if s.phase == .open {
                    Text(Format.group(s.chance * 100, digits: 0) + "% YES").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(T.value).fixedSize()
                }
            }
            .frame(height: 30)
            ZStack(alignment: .bottom) {
                FlexCoverLive(seed: market, radius: 14)
                HStack {
                    switch s.phase {
                    case .open:
                        Spacer()
                        Countdown(end: s.endTS).font(.system(size: 22, weight: .heavy)).foregroundStyle(L.paper)
                    case .waiting:
                        Stamp(text: "Waiting for the creator", green: false)
                        Spacer()
                    case .won, .lost:
                        Stamp(text: (s.winner ?? .yes).label + " won", green: s.phase == .won)
                        Spacer(minLength: 8)
                        if s.phase == .won {
                            Link(destination: PredictLink.url(market, s)) {
                                Text("Claim " + Format.usd(s.claim)).font(.system(size: 13, weight: .heavy)).foregroundStyle(L.ink).lineLimit(1).fixedSize()
                                    .padding(.horizontal, 12).frame(height: 28).background(L.paper, in: Capsule())
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
            .frame(height: 64)
            if s.phase == .open || s.phase == .waiting {
                HStack(spacing: 14) {
                    Pair(label: "You hold", value: Format.quantity(s.shares, digits: 2) + " " + s.side.label)
                    Pair(label: "Value", value: Format.usd(s.value))
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

struct FlexCoverLive: View {
    let seed: String
    var radius: CGFloat = 0
    var body: some View {
        CoverCanvas(seed: seed).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct Shade: View {
    var body: some View { LinearGradient(colors: [Color.black.opacity(0.05), Color.black.opacity(0.78)], startPoint: .top, endPoint: .bottom) }
}

struct PredictLock: View {
    let s: PredictLiveState
    let market: String
    var body: some View {
        let done = s.phase == .won || s.phase == .lost
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                FlexCoverLive(seed: market)
                Shade()
                VStack(alignment: .leading, spacing: 0) {
                    Text(done ? s.name : s.short).font(done ? .system(size: 22, weight: .bold, design: .serif) : .system(size: 15, weight: .bold)).lineLimit(2)
                    Spacer(minLength: 4)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        switch s.phase {
                        case .open:
                            Text(Format.group(s.sideChance * 100, digits: 0) + "%").font(.system(size: 40, weight: .heavy)).monospacedDigit().tracking(-1.2).frame(height: 40)
                            Text(s.side.label).font(.system(size: 15, weight: .heavy)).foregroundStyle(T.up)
                            Spacer(minLength: 6)
                            Countdown(end: s.endTS).font(.system(size: 24, weight: .heavy)).lineLimit(1).fixedSize()
                        case .waiting:
                            Stamp(text: "Waiting for the creator", green: false)
                            Spacer()
                        case .won, .lost:
                            Stamp(text: (s.winner ?? .yes).label + " won", green: s.phase == .won)
                            Spacer(minLength: 6)
                            if s.phase == .won {
                                Link(destination: PredictLink.url(market, s)) {
                                    Text(s.amounts ? "Claim " + Format.usd(s.claim) : "Claim").font(.system(size: 14, weight: .heavy)).foregroundStyle(L.ink).lineLimit(1).fixedSize()
                                        .padding(.horizontal, 14).frame(height: 32).background(L.paper, in: Capsule())
                                }
                            }
                        }
                    }
                }
                .foregroundStyle(L.paper)
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
            .frame(height: done ? 110 : 108)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if !done {
                HStack(spacing: 16) {
                    Pair(label: "You hold", value: (s.amounts ? Format.quantity(s.shares, digits: 2) + " " : "") + s.side.label)
                    if s.amounts { Pair(label: "Value", value: Format.usd(s.value)) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
            }
        }
        .foregroundStyle(L.paper)
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

struct PredictSmall: View {
    let row: PredictRow?
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let r = row {
                FlexCoverLive(seed: r.id)
                Shade()
                VStack(alignment: .leading, spacing: 6) {
                    Text(r.short).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    Countdown(end: r.endTS, short: true).font(.system(size: 12, weight: .bold)).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 22).background(Color.black.opacity(0.55), in: Capsule())
                    Spacer(minLength: 0)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(Format.group(r.sideChance * 100, digits: 0) + "%").font(.system(size: 32, weight: .heavy)).monospacedDigit().tracking(-1)
                        Text(r.side.label).font(.system(size: 13, weight: .heavy)).foregroundStyle(T.up)
                    }
                }
                .foregroundStyle(L.paper)
                .padding(12)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { LiveTile(size: 20, radius: 5); Text("Predict").font(.system(size: 13, weight: .bold)) }
                    Spacer()
                    Text("No market ending").font(.system(size: 13, weight: .bold)).foregroundStyle(T.label)
                }
                .foregroundStyle(L.paper).padding(14)
            }
        }
    }
}

struct PredictMedium: View {
    let rows: [PredictRow]
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(rows.prefix(3)) { r in
                VStack(alignment: .leading, spacing: 3) {
                    ZStack(alignment: .topLeading) {
                        FlexCoverLive(seed: r.id, radius: 12)
                        Text(chip(r)).font(.system(size: 11, weight: .heavy)).foregroundStyle(L.paper).lineLimit(1).fixedSize()
                            .padding(.horizontal, 7).frame(height: 20).background(Color.black.opacity(0.6), in: Capsule()).padding(6)
                    }
                    .frame(height: 70)
                    Text(r.short).font(.system(size: 12, weight: .bold)).lineLimit(1)
                    Text(Format.usd(r.phase == .won ? r.claim : r.value)).font(.system(size: 13, weight: .heavy)).monospacedDigit().lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(0..<max(0, 3 - min(3, rows.count)), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
        }
        .foregroundStyle(L.paper)
    }

    func chip(_ r: PredictRow) -> String {
        switch r.phase {
        case .open: Format.group(r.sideChance * 100, digits: 0) + "%"
        case .waiting: "Waiting"
        case .won: "Won"
        case .lost: "Lost"
        }
    }
}

struct PredictRect: View {
    let row: PredictRow?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.map { Format.group($0.sideChance * 100, digits: 0) + "% " + $0.side.label } ?? "Predict").font(.system(size: 15, weight: .heavy)).monospacedDigit().lineLimit(1)
            Text(row?.short ?? "No market ending").font(.system(size: 13, weight: .semibold)).lineLimit(1).opacity(0.9)
            if let r = row { Countdown(end: r.endTS, short: true).font(.system(size: 13, weight: .semibold)).lineLimit(1).opacity(0.9) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PredictCircle: View {
    let row: PredictRow?
    var body: some View {
        VStack(spacing: 0) {
            Text("ends").font(.system(size: 11, weight: .bold)).opacity(0.85)
            if let r = row { Countdown(end: r.endTS, short: true).font(.system(size: 13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5) } else { Text("0").font(.system(size: 13, weight: .heavy)) }
        }
        .padding(.horizontal, 6)
    }
}
