import SwiftUI
import XKit

struct HomeSections: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let edit = model.homeEditing, all = model.signals.settings.sections
        let shown = all.filter { s in
            switch s {
            case .lend: model.homeLendShown
            case .happening: model.happeningShown
            default: true
            }
        }
        ReorderStack(ids: shown, spacing: 18, enabled: edit, mode: .handle, demoName: "sections", commit: { o in model.signals.update { $0.sections = HomeSection.merge(o, into: $0.sections) } }) { s, dragging, g in
            SectionBlock(section: s, edit: edit, handle: g)
                .background { if edit { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(dragging ? X.paper : X.ink.opacity(0.04)) } }
        }
    }
}

struct SectionBlock: View {
    let section: HomeSection
    let edit: Bool
    let handle: AnyGesture<Void>?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if section == .lend {
                    Button { model.openLendPositions() } label: {
                        HStack(spacing: 8) {
                            Text(section.name).font(.x(.title)).lineLimit(1)
                            Spacer(minLength: 8)
                            LendEarned()
                        }
                        .foregroundStyle(X.ink)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPress())
                    .disabled(edit || !model.lend.loaded || model.lend.failed)
                } else {
                    Text(section.name).font(.x(.title)).lineLimit(1)
                    Spacer(minLength: 8)
                }
                if section == .positions { SortPill() }
                if edit, let handle {
                    DragHandle().gesture(handle).padding(.trailing, -10).accessibilityLabel("Move " + section.name)
                }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.45) { if !edit { withAnimation(X.easeOut) { model.homeEditing = true } } }
            .accessibilityAction(named: "Edit") { model.homeEditing = true }
            switch section {
            case .total: HomeTotal(compact: true)
            case .positions: PositionList(edit: edit)
            case .lend: HomeLend()
            case .happening: HomeHappening()
            case .market:
                HomeTiles()
                DataCredit().padding(.top, 8)
            }
        }
        .padding(.horizontal, edit ? 8 : 0)
        .padding(.top, edit ? 6 : 0)
        .padding(.bottom, edit ? 10 : 0)
    }
}

struct SortPill: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let st = model.signals.settings
        Menu {
            Picker("Sort", selection: Binding(get: { st.positionSort }, set: { v in model.signals.update { $0.positionSort = v } })) {
                ForEach(PositionSort.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Pin red to the top", isOn: Binding(get: { st.pinRed }, set: { v in model.signals.update { $0.pinRed = v } }))
        } label: {
            HStack(spacing: 6) {
                Text(st.positionSort.label).font(.x(.body, .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 10).frame(height: 32)
            .background(X.card, in: Capsule())
        }
        .accessibilityLabel("Sort positions")
        .accessibilityValue(st.positionSort.label)
    }
}

struct PositionLine: Identifiable {
    let position: Position
    let odds: Double?
    let level: OddsLevel
    let distance: Double
    let pnl: Double
    var id: String { position.id }
}

struct PositionList: View {
    let edit: Bool
    @Environment(AppModel.self) private var model

    var lines: [PositionLine] {
        guard let c = model.catalog else { return [] }
        return model.plainPortfolio.positions.compactMap { p in
            let q = model.perps.quotes[p.id], mark = q?.mark ?? model.prices[p.symbol]
            guard let r = q.flatMap({ q in q.liquidation.map { LiveRisk(title: LiveRisk.title(symbol: p.symbol, side: p.side, leverage: p.leverage), mark: q.mark, liquidation: $0, entry: p.entry, distance: PerpMath.distance(side: p.side, mark: q.mark, liquidation: $0)) } })
                    ?? c.asset(p.symbol)?.maintenance.flatMap({ LiveRisk.of(p, mark: mark, maintenance: $0) }) else { return nil }
            let o = model.withOdds(p, r)
            return PositionLine(position: p, odds: o.odds, level: OddsLevel(o.level), distance: r.distance, pnl: PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: mark))
        }
    }

    var body: some View {
        let st = model.signals.settings, all = lines
        let ranks = all.map { PositionRank(id: $0.id, odds: $0.odds, distance: $0.distance, size: $0.position.size * $0.position.entry, pnl: $0.pnl, red: $0.level == .hi) }
        let ids = PositionRank.order(ranks, sort: st.positionSort, manual: st.positionOrder, pin: st.pinRed)
        let by = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        if !ids.isEmpty {
            ReorderStack(ids: ids, spacing: 0, enabled: edit, mode: .handle, demoName: "positions", began: {
                if st.positionSort != .manual { model.signals.update { $0.positionOrder = ids; $0.positionSort = .manual } }
            }, commit: { o in
                model.signals.update { $0.positionOrder = o; $0.positionSort = .manual }
            }) { id, dragging, g in
                if let l = by[id] { PositionLineRow(line: l, handle: g, lifted: dragging) }
            }
            .background(RaisedShape(radius: 16, small: true))
            .clipShape(RoundedRectangle(cornerRadius: edit ? 0 : 16, style: .continuous))
        }
    }
}

struct PositionLineRow: View {
    let line: PositionLine
    let handle: AnyGesture<Void>?
    let lifted: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = line.position, red = line.level == .hi
        Button { model.openPerp(p.symbol) } label: {
            HStack(spacing: 10) {
                CoinIcon(symbol: p.symbol, size: 26)
                Text(p.symbol + " " + Format.leverageShort((p.leverage * 10).rounded() / 10) + " " + p.side.rawValue)
                    .font(.x(.body)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                Text(line.odds.map(OddsMath.percent) ?? LiveRisk.percent(line.distance))
                    .font(.x(.body)).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(red ? X.paper : line.odds == nil ? X.muted : line.level == .md ? X.down : X.ink)
                    .frame(width: 52, alignment: .trailing)
                    .accessibilityLabel(line.odds == nil ? "to liquidation" : "liquidation odds 24h")
                Text(Format.signedUSD(line.pnl)).font(.x(.body)).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(red ? X.paper : line.pnl < 0 ? X.down : X.up)
                    .frame(minWidth: 76, alignment: .trailing)
                if let handle { DragHandle(light: red).gesture(handle).padding(.trailing, -10).accessibilityLabel("Reorder " + p.symbol) }
            }
            .foregroundStyle(red ? X.paper : X.ink)
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background {
                if red { Rectangle().fill(X.down) } else if lifted { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.raise) }
            }
            .animation(DragFeel.glide, value: red)
        }
        .buttonStyle(RowPress())
        .onLongPressGesture(minimumDuration: 0.45) { if !model.homeEditing { withAnimation(X.easeOut) { model.homeEditing = true } } }
        .accessibilityAction(named: "Edit") { model.homeEditing = true }
    }
}
