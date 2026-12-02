#if DEBUG
import SwiftUI
import XKit

struct LivePreview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = model.liveRisk?.1 ?? LiveRisk(title: "SOL-PERP 10x long", mark: 71.19, liquidation: 67.18, entry: 73.8, distance: 0.056)
        ScrollView {
            VStack(spacing: 18) {
                LockCard(s: r)
                    .background(L.raise.opacity(0.86), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        LiveTile(size: 30, radius: 8)
                        Text(r.title).font(.system(size: 15, weight: .bold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Format.price(r.mark)).font(.system(size: 20, weight: .heavy)).monospacedDigit().fixedSize()
                    }
                    .foregroundStyle(L.paper)
                    ExpandedBottom(s: r, margin: URL(string: "oxiox://position/SOL")!)
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
                HStack {
                    LiveTile(size: 22, radius: 6)
                    Spacer()
                    Text(LiveRisk.percent(r.distance)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(L.value).fixedSize()
                }
                .padding(.leading, 8).padding(.trailing, 12)
                .frame(width: 212, height: 36)
                .background(.black, in: Capsule())
                Circle().fill(.black).frame(width: 36, height: 36)
                    .overlay(Circle().strokeBorder(L.value, lineWidth: 2).frame(width: 22, height: 22).overlay(LiveMark().fill(L.paper, style: FillStyle(eoFill: true)).frame(width: 14, height: 14)))
            }
            .padding(.horizontal, 12).padding(.top, 120)
        }
        .background(LinearGradient(colors: [X.inkTop, X.ink], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}
#endif
