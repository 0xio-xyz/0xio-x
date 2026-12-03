import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import XKit

struct AddCashTiles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(text: "Add cash")
            HStack(spacing: 8) {
                tile("Transfer in", icon: .transferIn, soon: false, tokens: ["USDC", "USDT", "SOL"]) { model.sheet = nil; model.openTransferIn() }
                tile("Cash", icon: .cash, soon: true) { model.sheet = .cashSoon }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    func tile(_ title: String, icon: CashGlyph.Kind, soon: Bool, tokens: [String] = [], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                CashGlyph(kind: icon)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(soon ? X.dim : X.ink))
                Text(title).font(.x(17, .bold)).foregroundStyle(soon ? X.muted : X.ink).lineLimit(1)
                HStack(spacing: 4) { ForEach(tokens, id: \.self) { CoinIcon(symbol: $0, size: 18).accessibilityLabel($0) } }.frame(height: 18)
            }
            .frame(maxWidth: .infinity).frame(height: 120)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(X.card))
            .contentShape(Rectangle())
        }
        .pressable(0.97)
    }
}

struct CashGlyph: View {
    enum Kind { case transferIn, cash }
    let kind: Kind
    var body: some View {
        Canvas { g, size in
            let s = size.width / 40, o = (size.width - 22 * s) / 2
            var p = Path()
            let pt = { (x: CGFloat, y: CGFloat) in CGPoint(x: o + x * s, y: o + y * s) }
            switch kind {
            case .transferIn:
                p.move(to: pt(11, 3)); p.addLine(to: pt(11, 14))
                p.move(to: pt(6, 9.5)); p.addLine(to: pt(11, 14.5)); p.addLine(to: pt(16, 9.5))
                p.move(to: pt(4, 18)); p.addLine(to: pt(18, 18))
            case .cash:
                p.addRoundedRect(in: CGRect(origin: pt(2.5, 5), size: CGSize(width: 17 * s, height: 12 * s)), cornerSize: CGSize(width: 3 * s, height: 3 * s))
                p.move(to: pt(2.5, 9)); p.addLine(to: pt(19.5, 9))
            }
            g.stroke(p, with: .color(X.paper), style: StrokeStyle(lineWidth: 2.1 * s, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

struct QRCodeView: View {
    let text: String
    let size: CGFloat

    static func modules(_ text: String) -> [[Bool]] {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let img = f.outputImage, let cg = CIContext().createCGImage(img, from: img.extent) else { return [] }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let grid = (0..<h).map { y in (0..<w).map { x in px[y * w + x] < 128 } }
        let rows = grid.indices.filter { grid[$0].contains(true) }, cols = (0..<w).filter { x in grid.contains { $0[x] } }
        guard let r0 = rows.first, let r1 = rows.last, let c0 = cols.first, let c1 = cols.last else { return [] }
        return (r0...r1).map { y in (c0...c1).map { grid[y][$0] } }
    }

    var body: some View {
        let m = Self.modules(text), n = max(1, m.count)
        Canvas { g, _ in
            let cell = size / CGFloat(n)
            let finder = { (x: Int, y: Int) -> Bool in (x < 7 && y < 7) || (x >= n - 7 && y < 7) || (x < 7 && y >= n - 7) }
            for (y, row) in m.enumerated() {
                for (x, on) in row.enumerated() where on && !finder(x, y) {
                    let r = CGRect(x: CGFloat(x) * cell + cell * 0.12, y: CGFloat(y) * cell + cell * 0.12, width: cell * 0.76, height: cell * 0.76)
                    g.fill(Path(roundedRect: r, cornerRadius: cell * 0.22), with: .color(X.ink))
                }
            }
            for (fx, fy) in [(0, 0), (n - 7, 0), (0, n - 7)] {
                let o = CGPoint(x: CGFloat(fx) * cell, y: CGFloat(fy) * cell)
                g.fill(Path(roundedRect: CGRect(origin: o, size: CGSize(width: 7 * cell, height: 7 * cell)), cornerRadius: 1.6 * cell), with: .color(X.ink))
                g.fill(Path(roundedRect: CGRect(x: o.x + cell, y: o.y + cell, width: 5 * cell, height: 5 * cell), cornerRadius: 1.1 * cell), with: .color(.white))
                g.fill(Path(roundedRect: CGRect(x: o.x + 2 * cell, y: o.y + 2 * cell, width: 3 * cell, height: 3 * cell), cornerRadius: 0.7 * cell), with: .color(X.ink))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("QR code of your Solana address")
    }
}

struct TokenChip: View {
    let symbol: String
    let label: String
    var body: some View {
        HStack(spacing: 6) {
            CoinIcon(symbol: symbol, size: 20)
            Text(label).font(.x(13, .bold)).lineLimit(1).fixedSize()
        }
        .padding(.leading, 4).padding(.trailing, 10).frame(height: 28)
        .background(Capsule().fill(X.card))
    }
}

struct TransferInView: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        let address = model.scope?.address ?? ""
        let compact = UIScreen.main.bounds.height < 700
        let px: CGFloat = compact ? 150 : 180
        VStack(spacing: 0) {
            ZStack {
                Text("Transfer in").font(.x(17, .bold))
                HStack { BackButton { model.pop() }.padding(.leading, -12); Spacer() }
            }
            .frame(height: 44)
            HStack(spacing: 6) {
                TokenChip(symbol: "USDC", label: "USDC")
                TokenChip(symbol: "USDT", label: "USDT")
                TokenChip(symbol: "SOL", label: "SOL")
            }
            .padding(.top, 4)
            QRCodeView(text: address, size: px)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white))
                .padding(.top, 16)
            VStack(spacing: 8) {
                TokenChip(symbol: "SOL", label: "Solana")
                Text(Self.grouped(address)).font(.system(size: 15, design: .monospaced)).tracking(0.6).lineSpacing(4).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.top, 14)
            Text("Send only on Solana").font(.x(15, .bold)).foregroundStyle(X.accent).padding(.top, 10)
            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = address
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                } label: {
                    Text(copied ? "Copied" : "Copy address").font(.x(16, .bold)).foregroundStyle(X.paper).frame(maxWidth: .infinity).frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.ink))
                        .contentTransition(.opacity)
                }
                .pressable(0.97)
                .accessibilityValue(copied ? "Copied" : "")
                ShareLink(item: address) {
                    Text("Share").font(.x(16, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.card))
                }
                .pressable(0.97)
            }
            .padding(.top, 16)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .background(X.paper)
        .animation(X.fade, value: copied)
        .sensoryFeedback(.success, trigger: copied) { _, n in n }
    }

    static func grouped(_ a: String) -> String {
        stride(from: 0, to: a.count, by: 11).map { i in
            let s = a.index(a.startIndex, offsetBy: i), e = a.index(s, offsetBy: min(11, a.count - i))
            return String(a[s..<e])
        }.joined(separator: " ")
    }
}
