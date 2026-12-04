import SwiftUI
import XKit

struct PredictPositionRow: View {
    let item: PredictPositionItem
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = item.market, now = model.now, t = Int64(now.timeIntervalSince1970)
        let lost = m.resolved && !item.claimable
        Button {
            if item.claimable { model.sheet = .predictClaim(m.id) } else { model.openPredictMarket(m.id) }
        } label: {
            HStack(spacing: 8) {
                Text(item.side.label).font(.x(.caption, .semibold)).tracking(0.4)
                    .foregroundStyle(item.side == .yes ? X.up : X.down)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(item.side == .yes ? X.yesTint : X.noTint))
                Text(m.title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                trailing(m, t, now)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .background(RaisedShape(radius: 18))
        .opacity(lost ? 0.6 : 1)
    }

    func word(_ t: String, _ c: Color = X.muted) -> some View { Text(t).font(.x(.value, .semibold)).foregroundStyle(c).fixedSize() }

    @ViewBuilder func trailing(_ m: ChainMarket, _ t: Int64, _ now: Date) -> some View {
        let shares = PredictUnits.usdc(item.shares)
        if m.open(at: t) {
            let p = m.price(at: t), v = shares * (item.side == .yes ? p : 1 - p)
            if m.endTS - t < 86400 {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.system(size: 12, weight: .bold))
                    Text(PredictFormat.ends(m, now))
                }
                .font(.x(.value, .semibold)).foregroundStyle(X.accent).fixedSize()
            } else {
                word(PredictFormat.ends(m, now))
            }
            Text(Format.usd(v)).font(.x(.body)).monospacedDigit().fixedSize()
        } else if !m.resolved {
            word("Waiting to settle")
            Text(PredictFormat.shares(item.shares)).font(.x(.body)).monospacedDigit().fixedSize()
        } else if item.claimable {
            word("Won", X.up)
            Text("+" + Format.usd(shares)).font(.x(.body)).foregroundStyle(X.up).monospacedDigit().fixedSize()
            XIcon(name: .expand, size: 14, color: X.muted).rotationEffect(.degrees(-90))
        } else {
            word("Lost")
            Text(Format.usd(0)).font(.x(.body)).foregroundStyle(X.muted).fixedSize()
        }
    }
}
