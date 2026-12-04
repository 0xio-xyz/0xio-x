import SwiftUI
import XKit

struct DotBar: View {
    let label: String
    let value: String
    let fraction: Double
    var color: Color = X.upDot
    var quads: Int? = nil
    var ends: (String, String)
    var stops: [Double] = []
    var heavy = false
    let set: (Double) -> Void
    let adjust: (Bool) -> Void
    @State private var snapped: Double?

    static let pitch: CGFloat = 9

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                Text(label).font(.x(heavy ? .value : .caption, heavy ? .medium : .regular)).foregroundStyle(X.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(value).font(.x(.title, .semibold)).tracking(-0.3).monospacedDigit().lineLimit(1)
                    .contentTransition(.numericText()).animation(X.press, value: value)
            }
            .frame(height: 26)
            GeometryReader { g in
                let n = quads ?? max(4, Geo.columns(width: g.size.width, cell: Self.pitch - 2, gap: 2))
                QuadRow(lit: Int((min(1, max(0, fraction)) * Double(n * 4)).rounded()), quads: n, color: color)
                    .padding(.vertical, 7)
                    .frame(width: g.size.width, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        let w = CGFloat(n) * Self.pitch - 2
                        let f = min(1, max(0, Double(v.location.x / max(1, w))))
                        let s = snap(f)
                        let hit: Double? = !stops.isEmpty && ([0] + stops + [1]).contains(s) ? s : nil
                        if hit != snapped { snapped = hit }
                        set(s)
                    })
            }
            .frame(height: 21)
            GeometryReader { g in
                let w = CGFloat(quads ?? max(4, Geo.columns(width: g.size.width, cell: Self.pitch - 2, gap: 2))) * Self.pitch - 2
                ZStack(alignment: .leading) {
                    HStack {
                        Text(ends.0)
                        Spacer()
                        Text(ends.1)
                    }
                    .frame(width: w)
                    ForEach(stops, id: \.self) { s in
                        Text("\(Int((Geo.unit(s) * 100).rounded()))%").fixedSize().position(x: Geo.share(s, of: w), y: 8)
                    }
                }
            }
            .font(.x(.caption, heavy ? .medium : .regular)).foregroundStyle(X.muted)
            .frame(height: 16)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: snapped) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: stops.isEmpty ? value : "")
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { adjust($0 == .increment) }
    }

    func snap(_ f: Double) -> Double {
        guard !stops.isEmpty else { return f }
        for s in [0] + stops + [1] where abs(f - s) < 0.025 { return s }
        return f
    }
}
