import SwiftUI
import XKit

struct SeedAvatar: View {
    let seed: String
    var size: CGFloat = 22

    static let palette = [X.accent, X.up, X.down, X.muted]

    var body: some View {
        let a = InviteAvatar(seed: seed), u = size / 21
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7 * u, style: .continuous).fill(Self.palette[a.color % Self.palette.count])
            ForEach(Array(a.cells.enumerated()), id: \.offset) { i, on in
                if on {
                    RoundedRectangle(cornerRadius: u, style: .continuous).fill(i == 4 ? X.ink : X.paper)
                        .frame(width: 4 * u, height: 4 * u)
                        .offset(x: (3 + CGFloat(i % 3) * 5) * u, y: (3 + CGFloat(i / 3) * 5) * u)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
