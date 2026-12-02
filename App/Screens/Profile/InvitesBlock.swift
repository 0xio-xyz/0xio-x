import SwiftUI
import UIKit
import XKit

struct InvitesBlock: View {
    let me: InviteMe?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Invited by").font(.x(16, .semibold)).foregroundStyle(X.muted).fixedSize()
                Spacer(minLength: 0)
                if let m = me {
                    PersonAvatar(person: m.invitedBy)
                    Text(InviteText.name(m.invitedBy)).font(.x(16, .bold)).lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .raised(18)
            ForEach(0..<max(3, me?.codes.count ?? 0), id: \.self) { i in
                if let c = me?.codes[safe: i] { InviteCodeRow(code: c) } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.card).frame(height: 56).opacity(0.6)
                }
            }
        }
        .animation(X.fade, value: me)
    }
}

struct InviteCodeRow: View {
    let code: InviteOwnCode
    @State private var copied = false
    @State private var taps = 0

    var body: some View {
        HStack(spacing: 8) {
            switch code.state {
            case .used:
                Text(InviteCode.format(code.code)).font(Self.mono).foregroundStyle(Color(hex: 0x9B998F)).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                PersonAvatar(person: code.usedBy)
                Text(InviteText.name(code.usedBy)).font(.x(16, .bold)).foregroundStyle(X.paper).lineLimit(1).truncationMode(.tail)
            case .revoked, .expired:
                Text(InviteCode.format(code.code)).font(Self.mono).foregroundStyle(X.dim).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                Text(code.state == .revoked ? "Revoked" : "Expired").font(.x(16, .bold)).foregroundStyle(X.muted).padding(.trailing, 6).fixedSize()
            case .available:
                Button(action: copy) {
                    HStack(spacing: 8) {
                        ZStack(alignment: .leading) {
                            Text(InviteCode.format(code.code)).font(Self.mono).opacity(copied ? 0 : 1)
                            Text("Copied").font(.x(17, .bold)).opacity(copied ? 1 : 0)
                        }
                        .foregroundStyle(X.ink).lineLimit(1).fixedSize()
                        .animation(.easeOut(duration: 0.16), value: copied)
                        XIcon(name: .copy, size: 16, color: X.muted)
                    }
                    .padding(.horizontal, 10).frame(height: 40)
                    .background(WellShape(radius: 12, fill: X.card))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -8)
                .accessibilityLabel(copied ? "Copied" : "Copy " + InviteCode.format(code.code))
                Spacer(minLength: 8)
                ShareLink(item: InviteCode.shareText(code.code, host: AppConfig.waitlist?.host ?? "x.0xio.xyz")) {
                    Text("Share").font(.x(15, .bold)).foregroundStyle(X.paper).padding(.horizontal, 14).frame(height: 32).fixedSize()
                }
                .buttonStyle(DepthPress(radius: 16, ink: true))
            }
        }
        .padding(.leading, 16).padding(.trailing, 10).frame(minHeight: 56)
        .background { if code.state == .used { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.ink) } else { RaisedShape(radius: 18) } }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }

    static let mono = Font.system(size: 17, weight: .bold, design: .monospaced)

    func copy() {
        UIPasteboard.general.string = InviteCode.format(code.code)
        taps += 1
        copied = true
        let t = taps
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            if taps == t { copied = false }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
