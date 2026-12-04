import SwiftUI
import XKit

struct PredictSectionView: View {
    let section: PredictSection
    @Environment(AppModel.self) private var model
    @State private var expanded = false

    var t: Int64 { Int64(model.now.timeIntervalSince1970) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PredictSectionHeader(section: section)
            VStack(alignment: .leading, spacing: 10) { content }.padding(.top, 12)
        }
    }

    func phase(_ p: PredictPhase) -> [PredictListed] { section.items.filter { $0.market.phase(at: t) == p } }

    @ViewBuilder var content: some View {
        let live = phase(.live), waiting = phase(.awaiting), settled = phase(.settled)
        switch section.topic {
        case .crypto, .stocks, .news:
            let lead = (live + waiting + settled)[0], rest = section.items.filter { $0.id != lead.id }
            if lead.market.phase(at: t) == .settled, let k1 = CryptoSettledCard.make(lead, model: model) { k1 } else { PredictCard(listed: lead) }
            if !rest.isEmpty {
                if section.topic == .news {
                    VStack(spacing: 0) { ForEach(rest) { HeadlineRow(listed: $0) } }
                } else {
                    VStack(spacing: 8) { ForEach(rest) { WatchRow(listed: $0) } }
                }
            }
        default:
            if (section.topic == .sports || section.topic == .culture) && live.count > 1 {
                LiveCarousel(items: live)
            } else {
                ForEach(live) { PredictCard(listed: $0) }
            }
            ForEach(waiting) { l in if section.topic == .tech { TechSplitCard(listed: l) } else { PredictCard(listed: l) } }
            if section.topic == .other {
                if !settled.isEmpty { OtherGrid(items: settled, expanded: $expanded) }
            } else if settled.count == 1 || (!settled.isEmpty && live.isEmpty && waiting.isEmpty) {
                settledLead(settled[0])
                if settled.count > 1 { CompactList(items: Array(settled.dropFirst()), expanded: $expanded) }
            } else if !settled.isEmpty {
                CompactList(items: settled, expanded: $expanded)
            }
        }
    }

    @ViewBuilder func settledLead(_ l: PredictListed) -> some View {
        switch section.topic {
        case .sports: SportsFinalCard(listed: l)
        case .culture: CulturePoster(listed: l)
        default: PredictCard(listed: l)
        }
    }
}

struct PredictSectionHeader: View {
    let section: PredictSection
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            glyph
            Text(section.topic.rawValue).font(titleFont).tracking(section.topic == .tech ? -0.9 : -0.44).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            Text(section.status).font(section.topic == .tech ? .mono(.value, .semibold) : .x(.value, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
        }
        .frame(height: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    var titleFont: Font {
        switch section.topic {
        case .news: .serif(.title)
        case .tech: .mono(.title, .bold)
        default: .x(.title)
        }
    }

    @ViewBuilder var glyph: some View {
        switch section.topic {
        case .crypto, .stocks:
            if let l = section.items.first(where: { PredictTopic.ticker($0.market.title) != nil }) { PredictGlyph(listed: l, size: 30) } else { tile(X.well) { MarkDots(color: X.muted) } }
        case .sports: CoverArt(seed: "Sports", width: 30, height: 30, radius: 9)
        case .culture:
            let faces = section.items.map(\.market.authority.base58).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(3)
            HStack(spacing: -8) {
                ForEach(Array(faces), id: \.self) { a in CoverArt(seed: a, width: 30, height: 30, round: true).padding(2).background(Circle().fill(X.paper)).padding(-2) }
            }
        case .news: tile(X.ink) { Text("N").font(.serif(.title)).foregroundStyle(X.paper) }
        case .tech: tile(X.well) { Text(">_").font(.mono(.caption, .semibold)).tracking(-0.7).foregroundStyle(X.ink) }
        case .other: tile(X.well) { QuadDots(columns: 2, lit: 4, on: X.muted, off: X.muted) }
        }
    }

    func tile<C: View>(_ fill: Color, @ViewBuilder _ c: () -> C) -> some View {
        c().frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
    }
}

struct LiveCarousel: View {
    let items: [PredictListed]
    var body: some View {
        GeometryReader { g in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(items) { PredictCard(listed: $0).frame(width: Geo.length(g.size.width - 58)) }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .padding(.horizontal, -16)
        }
        .frame(height: 300)
    }
}

struct WatchRow: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, t = Int64(model.now.timeIntervalSince1970)
        Button { model.openPredictMarket(m.id) } label: {
            HStack(spacing: 12) {
                PredictGlyph(listed: listed, size: 36, round: true)
                Text(m.title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                switch m.phase(at: t) {
                case .settled:
                    if let c = model.predictPrice(m)?.close { Text(PredictFormat.price(c)).font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize() }
                    if let w = m.winner { SideTag(side: w) }
                case .live:
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(PredictFormat.pct(m.chance(at: t))).font(.x(.title)).tracking(-0.3).monospacedDigit()
                        Text("YES").font(.x(.caption, .semibold)).foregroundStyle(X.up)
                    }
                    .fixedSize()
                case .awaiting: Text("Waiting").font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize()
                }
            }
            .padding(.horizontal, 14).frame(height: 52)
            .background(RaisedShape(radius: 20, small: true))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct HeadlineRow: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, t = Int64(model.now.timeIntervalSince1970), phase = m.phase(at: t)
        Button { model.openPredictMarket(m.id) } label: {
            HStack(spacing: 12) {
                Text(m.title).font(.serif(.title)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                CoverArt(seed: m.address.base58, width: 56, height: 56, radius: 12)
                    .overlay(alignment: .bottom) {
                        Text(phase == .live ? PredictFormat.pct(m.chance(at: t)) : phase == .awaiting ? "Wait" : m.winner?.label ?? "")
                            .font(.x(.caption, .semibold)).foregroundStyle(phase == .settled ? (m.winner == .yes ? X.up : X.down) : X.ink)
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(phase == .settled ? (m.winner == .yes ? X.yesTint : X.noTint) : X.paper))
                            .padding(.bottom, 4)
                    }
            }
            .padding(.horizontal, 4).frame(height: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct CompactRow: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, t = Int64(model.now.timeIntervalSince1970)
        Button { model.openPredictMarket(m.id) } label: {
            HStack(spacing: 10) {
                PredictGlyph(listed: listed, size: 28)
                Text(m.title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                switch m.phase(at: t) {
                case .settled:
                    if let w = m.winner { SideTag(side: w) }
                    Text(PredictFormat.day(m.endTS)).font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize()
                case .live: Text(PredictFormat.pct(m.chance(at: t)) + " YES").font(.x(.value, .semibold)).foregroundStyle(X.accent).fixedSize()
                case .awaiting: Text("Waiting").font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize()
                }
            }
            .padding(.horizontal, 10).frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }
}

struct CompactList: View {
    let items: [PredictListed]
    @Binding var expanded: Bool

    var body: some View {
        let shown = expanded ? items : Array(items.prefix(2)), rest = Array(items.dropFirst(2))
        VStack(spacing: 0) {
            ForEach(shown) { CompactRow(listed: $0) }
            if !rest.isEmpty {
                Button { withAnimation(X.easeOut) { expanded.toggle() } } label: {
                    HStack(spacing: 10) {
                        if !expanded {
                            HStack(spacing: -6) { ForEach(rest.prefix(5)) { CoverArt(seed: $0.market.address.base58, width: 22, height: 22, radius: 6) } }
                        }
                        Text(expanded ? "Show fewer" : "\(rest.count) more settled").font(.x(.body)).foregroundStyle(X.muted)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 48).contentShape(Rectangle())
                }
                .buttonStyle(RowStyle())
            }
        }
        .padding(4)
        .background(RaisedShape(radius: 18))
    }
}

struct CryptoSettledCard: View {
    let listed: PredictListed
    let symbol: String
    let target: Double
    @Environment(AppModel.self) private var model

    @MainActor static func make(_ l: PredictListed, model: AppModel) -> CryptoSettledCard? {
        guard let target = PredictTarget.stated(l.market.title), let sym = PredictTopic.ticker(l.market.title) else { return nil }
        return CryptoSettledCard(listed: l, symbol: sym, target: target)
    }

    func chart(_ m: ChainMarket) -> (points: [Double], window: ClosedRange<Int>)? {
        guard let path = model.predictPrice(m)?.path else { return nil }
        let span = max(m.endTS - m.startTS, 600)
        let all = path.window(m.startTS - span / 2, m.endTS + span / 2)
        guard all.count > 3, let a = all.firstIndex(where: { $0.time >= Double(m.startTS) }), let b = all.lastIndex(where: { $0.time <= Double(m.endTS) }), a <= b else { return nil }
        return (all.map(\.price), a...b)
    }

    var body: some View {
        let m = listed.market, close = model.predictPrice(m)?.close, c = chart(m)
        Button { model.openPredictMarket(m.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        PredictGlyph(listed: listed, size: 26)
                        Text(symbol).font(.x(.body))
                        Text((close.map(PredictFormat.price) ?? "") + " at close").font(.x(.value)).foregroundStyle(X.muted).opacity(close == nil ? 0 : 1)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    if let w = m.winner { SideTag(side: w) }
                }
                .frame(height: 32)
                Text(m.title).font(.x(.title)).lineLimit(1).truncationMode(.tail).padding(.top, 2)
                ZStack {
                    if let c {
                        WindowChart(points: c.points, target: target, window: c.window, color: m.winner == .yes ? X.upDot : X.downDot).transition(.opacity)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(X.ink.opacity(0.04))
                    }
                }
                .frame(height: 76).padding(.top, 10).padding(.bottom, 2)
                .animation(X.fade, value: c == nil)
                HStack(spacing: 14) {
                    Stat(label: "Target", value: PredictFormat.price(target))
                    Stat(label: "Ran", value: PredictFormat.ran(m))
                    Stat(label: "Settled", value: PredictFormat.day(m.endTS))
                    Spacer(minLength: 0)
                }
                .frame(height: 18).padding(.top, 12)
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
            .background(RaisedShape(radius: X.r1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct SportsFinalCard: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market
        Button { model.openPredictMarket(m.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        CoverArt(seed: m.address.base58, width: 26, height: 26, radius: 8)
                        Text("Final").font(.x(.body))
                    }
                    Spacer(minLength: 8)
                    Text(PredictFormat.stamp(m.endTS)).font(.x(.value, .semibold)).foregroundStyle(X.inkMuted).lineLimit(1)
                }
                .frame(height: 32)
                Text(m.title).font(.x(.title)).lineLimit(1).truncationMode(.tail).padding(.top, 2)
                HStack(spacing: 6) { half(.yes); half(.no) }.frame(height: 60).padding(.top, 12)
                HStack(spacing: 14) {
                    Stat(label: "Ran", value: PredictFormat.ran(m), dark: true)
                    Stat(label: "Settled", value: PredictFormat.day(m.endTS), dark: true)
                    Stat(label: "By", value: PredictFormat.mid(m.authority.base58), mono: true, dark: true)
                    Spacer(minLength: 0)
                }
                .frame(height: 18).padding(.top, 12)
            }
            .foregroundStyle(X.paper)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
            .background(InkShape(radius: X.r1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }

    func half(_ o: Outcome) -> some View {
        let won = listed.market.winner == o
        return HStack {
            Text(o.label).font(.x(.title))
            Spacer(minLength: 0)
            if won { Text("Won").font(.x(.body)) }
        }
        .foregroundStyle(won ? X.paper : Color(hex: 0xA9A7A0))
        .padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(won ? (o == .yes ? X.up : X.down) : X.paper.opacity(0.08)))
    }
}

struct CulturePoster: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market
        Button { model.openPredictMarket(m.id) } label: {
            FlexCover(seed: m.address.base58)
                .overlay {
                    LinearGradient(stops: [.init(color: X.ink.opacity(0.15), location: 0), .init(color: X.ink.opacity(0.35), location: 0.3), .init(color: X.ink.opacity(0.88), location: 0.78)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .top) {
                    HStack { CoverPill(text: "Culture"); Spacer(minLength: 8); CoverPill(text: PredictFormat.day(m.endTS)) }.padding(.horizontal, 16).padding(.top, 14)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(m.title).font(.serif(.display)).tracking(-0.26).lineSpacing(2).lineLimit(3).foregroundStyle(X.paper).multilineTextAlignment(.leading)
                        if let w = m.winner {
                            Text(w.label + " won").font(.x(.body)).foregroundStyle(X.paper).padding(.horizontal, 14).frame(height: 32)
                                .background(Capsule().fill(w == .yes ? X.up : X.down)).padding(.top, 12)
                        }
                    }
                    .padding(.horizontal, 18).padding(.bottom, 18)
                }
                .frame(height: 236)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct TechSplitCard: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, t = Int64(model.now.timeIntervalSince1970)
        Button { model.openPredictMarket(m.id) } label: {
            HStack(spacing: 0) {
                CoverArt(seed: m.address.base58, width: 150, height: 196)
                    .overlay(alignment: .topLeading) { CoverPill(text: "Tech").padding(12) }
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(m.waitingDays(at: t))").font(.x(.display)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.5).frame(height: 34, alignment: .leading)
                    Text("days waiting").font(.x(.body)).foregroundStyle(X.muted).padding(.top, 2)
                    Spacer(minLength: 4)
                    Text(m.title).font(.x(.body)).lineLimit(2).lineSpacing(2).multilineTextAlignment(.leading)
                    Stat(label: "Held", value: PredictFormat.usd(listed.pool)).padding(.top, 8)
                }
                .foregroundStyle(X.ink)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 196)
            .background(RaisedShape(radius: X.r1))
            .clipShape(RoundedRectangle(cornerRadius: X.r1, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct OtherGrid: View {
    let items: [PredictListed]
    @Binding var expanded: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = expanded ? items : Array(items.prefix(7))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4), spacing: 8) {
            ForEach(shown) { tile($0) }
            Button { if items.count > 7 { withAnimation(X.easeOut) { expanded.toggle() } } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(items.count)").font(.x(.title)).foregroundStyle(X.ink)
                    Text("settled").font(.x(.value, .semibold)).foregroundStyle(X.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.well))
            }
            .buttonStyle(PressCard())
            .disabled(items.count <= 7)
        }
    }

    func tile(_ l: PredictListed) -> some View {
        Button { model.openPredictMarket(l.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                FlexCover(seed: l.market.address.base58, radius: 12).frame(height: 52)
                    .overlay(alignment: .bottomLeading) {
                        if let w = l.market.winner {
                            Text(w.label).font(.x(.caption, .semibold)).foregroundStyle(w == .yes ? X.up : X.down).padding(.horizontal, 6).frame(height: 18)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(w == .yes ? X.yesTint : X.noTint)).padding(6)
                        }
                    }
                Text(l.market.title).font(.x(.value, .semibold)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail).frame(height: 16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct PredictTiles: View {
    let board: PredictBoard
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = Int64(model.now.timeIntervalSince1970), aw = board.awaiting, pos = model.predict.positions(at: model.now)
        let longest = aw.map { $0.market.waitingDays(at: t) }.max() ?? 0, held = aw.reduce(UInt64(0)) { $0 + $1.pool }
        let claim = model.predict.claimable(at: model.now)
        if pos.isEmpty {
            if !aw.isEmpty {
                Button { model.sheet = .predictList("await") } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(aw.count)").font(.x(.display)).tracking(-0.56).foregroundStyle(X.ink)
                            Text("awaiting the creator").font(.x(.body)).foregroundStyle(X.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 16) {
                            Stat(label: "Longest", value: "\(longest) days")
                            Stat(label: "Held", value: PredictFormat.usd(held))
                            Spacer(minLength: 0)
                            QuadDots(columns: min(20, max(1, (longest + 6) / 7)), lit: 99, on: X.ink.opacity(0.55), off: X.off)
                        }
                    }
                    .padding(14).frame(height: 92)
                    .background(RaisedShape(radius: 22))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressCard())
            }
        } else {
            HStack(spacing: 10) {
                tile(value: "\(aw.count)", label: "awaiting", fraction: Double((longest + 6) / 7) / 30, on: X.ink.opacity(0.55)) { model.sheet = .predictList("await") }
                if claim > 0 {
                    tile(value: PredictFormat.usd(claim), label: "to claim", green: true, fraction: min(1, Double(pos.count) / 15), on: X.ink) { model.sheet = .predictList("mine") }
                } else {
                    tile(value: "\(pos.count)", label: pos.count == 1 ? "position" : "positions", fraction: min(1, Double(pos.count) / 15), on: X.ink) { model.sheet = .predictList("mine") }
                }
            }
        }
    }

    func tile(value: String, label: String, green: Bool = false, fraction: Double, on: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value).font(.x(.display)).tracking(-0.56).foregroundStyle(green ? X.up : X.ink).lineLimit(1).minimumScaleFactor(0.6)
                    Text(label).font(.x(.body)).foregroundStyle(X.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                GeometryReader { g in
                    let n = QuadDots.fit(g.size.width)
                    QuadDots(columns: n, lit: Int((min(1, max(0, fraction)) * Double(n * 2)).rounded()), on: on, off: X.off)
                }
                .frame(height: 8)
            }
            .padding(14).frame(height: 84)
            .background(RaisedShape(radius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}
