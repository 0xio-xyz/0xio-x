import SwiftUI
import XKit

enum OrderEditText {
    static func kind(_ k: OrderEditKind) -> String {
        switch k {
        case .takeProfit: "Take profit"
        case .stopLoss: "Stop loss"
        case .limitBuy: "Limit buy"
        case .limitSell: "Limit sell"
        }
    }

    static func problem(_ p: OrderEditProblem, _ c: OrderEdit.Context? = nil, size: (Double) -> String = { Format.quantity($0, digits: 4) }) -> String {
        let long = c?.long ?? true
        let mark = c.map { " " + Format.price($0.mark) } ?? ""
        switch p {
        case .noPrice: return "Enter a price"
        case .noSize: return "Enter a size"
        case .unchanged: return ""
        case .takeProfitSide: return "Take profit must be " + (long ? "above" : "below") + " the mark" + mark
        case .stopLossSide: return "Stop loss must be " + (long ? "below" : "above") + " the mark" + mark
        case .pastLiquidation: return "Stop loss must be " + (long ? "above" : "below") + " liquidation" + (c?.liquidation.map { " " + Format.price($0) } ?? "")
        case .overPosition: return "Larger than the position" + (c?.position.map { " (" + size($0) + ")" } ?? "")
        case .limitBuySide: return "A limit buy must be below the mark" + mark
        case .limitSellSide: return "A limit sell must be above the mark" + mark
        case .notEnoughMargin: return "Not enough free margin" + (c?.freeMargin.flatMap { $0.isFinite ? " (" + Format.usd($0) + ")" : nil } ?? "")
        }
    }
}

struct EditCompare: View {
    let edit: OrderEdit
    let title: String
    let size: (Double) -> String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                Text("Now").frame(width: 92, alignment: .trailing)
                Text("New").frame(width: 92, alignment: .trailing)
            }
            .font(.x(.caption)).foregroundStyle(X.muted).frame(height: 28)
            row(edit.kind == .limitBuy || edit.kind == .limitSell ? "Limit price" : "Trigger price", Format.price(edit.oldPrice), Format.price(edit.price),
                color: edit.kind == .takeProfit ? X.up : edit.kind == .stopLoss ? X.down : X.ink)
            row("Size", size(edit.oldSize), size(edit.size))
            if edit.kind == .limitBuy || edit.kind == .limitSell {
                row("Order value", Format.usd(edit.oldPrice * edit.oldSize), Format.usd(edit.price * edit.size))
            }
        }
    }

    func row(_ label: String, _ old: String, _ new: String, color: Color = X.ink) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.x(.body, .regular)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
            Text(old).font(.x(.value)).foregroundStyle(X.muted).strikethrough(old != new, color: X.muted).frame(width: 92, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.8)
            Text(new).font(.x(.value, .semibold)).foregroundStyle(color).frame(width: 92, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(height: 44)
    }
}

struct OrderLine: Identifiable, Equatable {
    enum Venue: Equatable {
        case velocity(VelocityOpenOrder)
        case jupiter(PublicKey, JupiterPositionRequest)
    }

    let id: String
    let symbol: String
    let kind: OrderEditKind?
    let price: Double
    let size: Double
    let raw: UInt64
    let venue: Venue

    var usd: Bool { if case .jupiter = venue { true } else { false } }
    var label: String { (kind.map(OrderEditText.kind) ?? "Pending") + " " + symbol }
    var color: Color { kind == .takeProfit ? X.up : kind == .stopLoss ? X.down : X.ink }
    func sizeText(_ v: Double) -> String { usd ? Format.usd(v) : Format.quantity(v, digits: 4) + " " + symbol }
}

extension PerpStore {
    var orderLines: [OrderLine] {
        let velocity = orders.map { o -> OrderLine in
            let name = book?.perp[o.market]?.name ?? ""
            let symbol = name.hasSuffix("-PERP") ? String(name.dropLast(5)) : name
            let trigger = o.kind == .triggerMarket || o.kind == .triggerLimit
            return OrderLine(id: "v\(o.id)", symbol: symbol, kind: VelocityEdit.kind(o), price: Double(trigger ? o.triggerPrice : o.price) / 1e6,
                             size: Double(o.base - o.filled) / 1e9, raw: o.base - o.filled, venue: .velocity(o))
        }
        let jup = jupiter.requests.filter { !$0.1.executed }.map { k, r -> OrderLine in
            let held = jupiter.account?.positions.first { $0.address == r.position }
            let size = held.map { JupiterEdit.size(r, position: $0) } ?? r.sizeUsdDelta
            return OrderLine(id: "j" + k.base58, symbol: JupiterMarket.of(custody: r.custody)?.rawValue ?? "", kind: JupiterEdit.kind(r),
                             price: Double(r.triggerPrice ?? r.priceSlippage ?? 0) / 1e6, size: Double(size) / 1e6, raw: size, venue: .jupiter(k, r))
        }
        return velocity + jup
    }

    func line(_ id: String) -> OrderLine? { orderLines.first { $0.id == id } }

    func editContext(_ l: OrderLine) -> OrderEdit.Context? {
        switch l.venue {
        case let .velocity(o):
            guard let b = book, let u = account?.user else { return nil }
            return VelocityEdit.context(b, user: u, order: o)
        case let .jupiter(_, r):
            guard let b = jupiter.book, let a = jupiter.account else { return nil }
            return JupiterEdit.context(b, account: a, request: r, now: jupiter.now)
        }
    }
}

struct PerpPanelPT1: View {
    @Binding var panel: String
    @Environment(AppModel.self) private var model
    @State private var positionID: String?
    @State private var orderID: String?

    var body: some View {
        let store = model.perps, lines = store.orderLines
        VStack(alignment: .leading, spacing: 8) {
            PSeg(items: [("pos", count("Positions", store.entries.count)), ("ord", count("Orders", lines.count)), ("his", "History")], selection: $panel, font: .x(.value))
                .padding(.bottom, 2)
            switch panel {
            case "pos": positions(store)
            case "ord": orders(store, lines)
            default: history(store)
            }
        }
        .animation(X.fade, value: panel)
        #if DEBUG
        .task {
            guard let k = DebugScene.arg("-XOrder").flatMap(Int.init) else { return }
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(1))
                let lines = model.perps.orderLines
                if lines.count > k { orderID = lines[k].id; return }
            }
        }
        #endif
        .sheet(item: Binding(get: { positionID.map(SheetID.init) }, set: { positionID = $0?.id })) { s in
            PositionSheet(id: s.id)
                .presentationDetents([.height(PositionSheet.height)]).presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
                .environment(model)
        }
        .sheet(item: Binding(get: { orderID.map(SheetID.init) }, set: { orderID = $0?.id })) { s in
            OrderSheet(id: s.id).environment(model)
        }
    }

    struct SheetID: Identifiable { let id: String }

    func count(_ t: String, _ n: Int) -> String { n > 0 ? t + " \(n)" : t }

    @ViewBuilder func positions(_ store: PerpStore) -> some View {
        if store.venue == .velocity { VelocityAccountTile() }
        if store.entries.isEmpty { empty("No positions") }
        let sorted = store.entries.sorted { distance($0.1) < distance($1.1) }
        ForEach(sorted, id: \.0.id) { p, q in
            Button { positionID = p.id } label: {
                HStack(spacing: 10) {
                    CoinIcon(symbol: p.symbol, size: 26)
                    Text(p.symbol).font(.x(.body)).lineLimit(1).truncationMode(.tail).layoutPriority(0)
                    Text((p.side == .long ? "Long " : "Short ") + Format.leverageShort((p.leverage * 10).rounded() / 10))
                        .font(.x(.value)).foregroundStyle(p.side == .long ? X.up : X.down).lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    QuadRow(lit: Int((min(1, distance(q) / 0.25) * 32).rounded()), quads: 8, color: distance(q) < 0.05 ? X.accent : X.ink).fixedSize()
                    Rolling(text: Format.signedUSD(q.pnl), font: .x(.body), color: q.pnl >= 0 ? X.up : X.down).lineLimit(1).fixedSize().frame(minWidth: 74, alignment: .trailing)
                }
                .padding(.horizontal, 14).frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(DepthPress(radius: 18))
            .accessibilityLabel(p.symbol + " " + p.side.rawValue + " " + Format.signedUSD(q.pnl))
        }
    }

    func distance(_ q: PositionQuote) -> Double { q.liquidation.map { q.mark > 0 ? abs(q.mark - $0) / q.mark : 1 } ?? 1 }

    @ViewBuilder func orders(_ store: PerpStore, _ lines: [OrderLine]) -> some View {
        if lines.isEmpty { empty("No open orders") }
        ForEach(lines) { l in
            Button { orderID = l.id } label: {
                HStack(spacing: 10) {
                    CoinIcon(symbol: l.symbol, size: 24)
                    Text(l.label).font(.x(.body)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(l.sizeText(l.size)).font(.x(.value)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
                    Text(Format.price(l.price)).font(.x(.value, .semibold)).foregroundStyle(l.color).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 62, alignment: .trailing)
                }
                .padding(.horizontal, 14).frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(DepthPress(radius: 16))
        }
    }

    @ViewBuilder func history(_ store: PerpStore) -> some View {
        if store.history.isEmpty { empty("No trades yet") }
        if store.funding != 0 {
            HStack {
                Text("Funding net").font(.x(.value)).foregroundStyle(X.muted)
                Spacer()
                Text(Format.signedUSD(store.funding)).font(.x(.value, .semibold)).foregroundStyle(store.funding >= 0 ? X.up : X.down)
            }
            .padding(.horizontal, 16).frame(height: 44).raised(16)
        }
        let groups = Dictionary(grouping: store.history) { Calendar.current.startOfDay(for: $0.at) }.sorted { $0.key > $1.key }
        ForEach(groups, id: \.key) { day, fills in
            Text(dayLabel(day)).font(.x(.caption)).foregroundStyle(X.muted).padding(.horizontal, 4).frame(height: 24, alignment: .bottom)
            VStack(spacing: 0) {
                ForEach(fills) { f in
                    HStack(spacing: 10) {
                        Text(f.at.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))).font(.x(.caption)).foregroundStyle(X.muted).frame(width: 36, alignment: .leading)
                        CoinIcon(symbol: f.symbol, size: 20)
                        Text((f.close ? "Closed " : "Opened ") + f.side.rawValue + " " + f.symbol).font(.x(.body, .medium)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        if let p = f.pnl {
                            Text(Format.signedUSD(p)).font(.x(.value, .semibold)).foregroundStyle(p >= 0 ? X.up : X.down).fixedSize()
                        } else {
                            Text(Format.price(f.price)).font(.x(.value, .semibold)).fixedSize()
                        }
                    }
                    .padding(.horizontal, 16).frame(height: 44)
                }
            }
            .padding(.vertical, 4)
            .raised(18)
        }
    }

    func dayLabel(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }

    func empty(_ t: String) -> some View {
        Text(t).font(.x(.body, .medium)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 44).raised(18)
    }
}

struct PositionSheet: View {
    static let height: CGFloat = 330
    let id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack {
            if let (p, q) = model.perps.entries.first(where: { $0.0.id == id }) {
                PerpPositionCard(position: p, quote: q)
            } else {
                Text("Position closed").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 16).padding(.top, 24)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct OrderSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @State private var stage: Stage = .detail
    @State private var detent: PresentationDetent = .height(OrderSheet.detailHeight)
    @State private var price = ""
    @State private var size = ""
    @State private var field: Field = .price
    @State private var fresh = true
    @State private var start = ("", "")
    @State private var frozen: OrderLine?

    static let detailHeight: CGFloat = 340
    static let editHeight: CGFloat = 600
    enum Stage: Equatable { case detail, edit, review, cancel }
    enum Field { case price, size }

    var store: PerpStore { model.perps }
    var line: OrderLine? { frozen ?? store.line(id) }

    var body: some View {
        Group {
            if let l = line {
                switch stage {
                case .detail: detail(l)
                case .edit: edit(l)
                case .review: review(l, cancel: false)
                case .cancel: review(l, cancel: true)
                }
            } else {
                Text("Order gone").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(X.fade, value: stage)
        #if DEBUG
        .task {
            guard let l = line, DebugScene.arg("-XEdit") != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            begin(l)
            if let p = DebugScene.arg("-XEditPrice") { price = p; fresh = false }
            if let z = DebugScene.arg("-XEditSize") { size = z }
            if DebugScene.arg("-XEditReview") != nil, check(l).0 == nil { try? await Task.sleep(for: .seconds(1)); go(.review, l) }
        }
        #endif
        .presentationDetents([.height(Self.detailHeight), .height(Self.editHeight), .large], selection: $detent)
        .presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
    }

    func go(_ s: Stage, _ l: OrderLine) {
        if s != .detail { frozen = l }
        stage = s
        detent = s == .detail ? .height(Self.detailHeight) : s == .edit ? .height(Self.editHeight) : .large
    }

    func mark(_ l: OrderLine) -> Double? { store.editContext(l)?.mark ?? (l.usd ? store.jupiter.price(l.symbol) : store.mark(l.symbol)) }

    func detail(_ l: OrderLine) -> some View {
        let ctx = store.editContext(l)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                CoinIcon(symbol: l.symbol, size: 26)
                Text(l.label).font(.x(.title)).lineLimit(1).truncationMode(.tail)
            }
            .frame(height: 24).padding(.top, 28).padding(.bottom, 10)
            KVRow(l.kind == .limitBuy || l.kind == .limitSell ? "Limit price" : "Trigger price", Format.price(l.price), color: l.color)
            KVRow("Size", l.sizeText(l.size))
            KVRow(label: "Mark") { Rolling(text: mark(l).map(Format.price) ?? " ", font: .x(.body, .medium)) }
            KVRow("Position", ctx.flatMap { c in c.position.map { ((c.long ?? true) ? "Long " : "Short ") + l.sizeText($0) } } ?? "None")
            HStack(spacing: 8) {
                SoftAction(title: "Cancel order") { go(.cancel, l) }
                if l.kind != nil { PrimaryButton(title: "Edit") { begin(l) } }
            }
            .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    func begin(_ l: OrderLine) {
        price = AmountInput.floor(l.price, decimals: Format.priceDigits(l.price))
        size = AmountInput.floor(l.size, decimals: l.usd ? 2 : 4)
        start = (price, size)
        field = .price
        fresh = true
        go(.edit, l)
    }

    func check(_ l: OrderLine) -> (OrderEditProblem?, OrderEdit.Context?) {
        guard let kind = l.kind else { return (.noPrice, nil) }
        let c = store.editContext(l)
        guard let c else { return (.noPrice, nil) }
        return (OrderEdit.check(kind: kind, oldPrice: l.price, oldSize: l.size, price: newPrice(l), size: price == start.0 && size == start.1 ? l.size : newSize(l), c), c)
    }

    func edit(_ l: OrderLine) -> some View {
        let (problem, ctx) = check(l)
        return VStack(spacing: 0) {
            SheetTitle(text: "Edit " + (l.kind.map(OrderEditText.kind)?.lowercased() ?? "order") + " " + l.symbol)
            HStack(spacing: 8) {
                fieldBox(.price, l.kind == .limitBuy || l.kind == .limitSell ? "Limit price" : "Trigger price", price, unit: "")
                fieldBox(.size, "Size", size, unit: l.usd ? "USD" : l.symbol)
            }
            KVRow(label: "Mark") { Rolling(text: ctx.map { Format.price($0.mark) } ?? " ", font: .x(.body, .medium)) }
            if l.kind == .limitBuy || l.kind == .limitSell {
                KVRow("Free margin", ctx?.freeMargin.map { $0.isFinite ? Format.usd($0) : "Reduce only" } ?? " ")
            } else {
                KVRow("Position", ctx?.position.map(l.sizeText) ?? "None")
            }
            Text(problem.map { OrderEditText.problem($0, ctx, size: l.sizeText) } ?? " ")
                .font(.x(.value)).foregroundStyle(X.down).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading).frame(height: 22)
            Keypad { press($0, l) }.padding(.top, 4)
            PrimaryButton(title: "Review", enabled: problem == nil) { go(.review, l) }.padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    func fieldBox(_ f: Field, _ label: String, _ value: String, unit: String) -> some View {
        Button { field = f; fresh = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.x(.caption)).foregroundStyle(X.muted).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value.isEmpty ? "0" : value).font(.x(.title)).foregroundStyle(value.isEmpty ? X.dim : X.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    if !unit.isEmpty { Text(unit).font(.x(.value)).foregroundStyle(X.muted).lineLimit(1).fixedSize() }
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 56)
            .background { if field == f { RaisedShape(radius: 14, small: true) } else { WellShape(radius: 14) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func press(_ k: String, _ l: OrderLine) {
        let digits = field == .price ? Format.priceDigits(l.price) : l.usd ? 2 : 4
        let start = fresh && k != "del" ? "" : (field == .price ? price : size)
        fresh = false
        let next = AmountInput.press(k, to: start, maxDecimals: digits)
        if field == .price { price = next } else { size = next }
    }

    func newPrice(_ l: OrderLine) -> Double { price == start.0 ? l.price : AmountInput.value(price) }
    func newSize(_ l: OrderLine) -> Double { size == start.1 ? l.size : AmountInput.value(size) }
    func raw(_ v: Double, _ scale: Double) -> UInt64 { UInt64((v * scale).rounded()) }

    @ViewBuilder func review(_ l: OrderLine, cancel: Bool) -> some View {
        let p = newPrice(l), z = size == start.1 ? nil : newSize(l)
        switch l.venue {
        case let .velocity(o):
            PerpReviewSheet(intent: cancel ? .cancel(order: o.id) : .edit(order: o.id, base: z.map { raw($0, 1e9) } ?? l.raw, price: raw(p, 1e6)))
        case let .jupiter(k, r):
            JupiterReviewSheet(intent: cancel ? .cancel(request: k, r) : .edit(request: k, r, price: raw(p, 1e6), sizeUsd: z.map { raw($0, 1e6) } ?? l.raw))
        }
    }
}

struct SoftAction: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 44)
        }
        .buttonStyle(DepthPress(radius: 22, small: false))
    }
}
