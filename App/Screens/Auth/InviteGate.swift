import SwiftUI
import UIKit
import XKit

enum InviteText {
    static func error(_ c: InviteCheck) -> String? {
        switch c {
        case .invalid: "Not an invite code"
        case .used: "Already used"
        case .expired: "Expired"
        case .revoked: "Revoked"
        case .offline: "Offline"
        case .limited: "Too many tries"
        case .valid: nil
        }
    }

    static func name(_ p: InvitePerson?) -> String { p?.name ?? "Friend" }
}

struct PersonAvatar: View {
    let person: InvitePerson?
    var size: CGFloat = 22
    var body: some View {
        if let s = person?.seed { SeedAvatar(seed: s, size: size) } else {
            RoundedRectangle(cornerRadius: size / 3, style: .continuous).fill(X.ink)
                .frame(width: size, height: size)
                .overlay(MarkView(size: size * 0.62, color: X.paper))
                .accessibilityHidden(true)
        }
    }
}

struct StatusDots: View {
    var color: Color = X.ink
    var running = false
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                    .opacity(running && on && !still ? 0.25 : 1)
                    .animation(running && !still ? .easeInOut(duration: 0.45).repeatForever().delay(Double(i) * 0.15) : .default, value: on)
            }
        }
        .onAppear { on = running }
        .accessibilityHidden(true)
    }
}

struct InviteChip: View {
    let title: String
    var ink = false
    var k: CGFloat = 1
    var icon: IconName? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { XIcon(name: icon, size: 16, color: ink ? X.paper : X.ink) }
                Text(title).font(.x(15 * k, .bold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(ink ? X.paper : X.ink)
            .padding(.horizontal, 14).frame(height: 32 * k)
            .contentShape(Capsule())
        }
        .buttonStyle(DepthPress(radius: 16 * k, ink: ink))
    }
}

struct BusyButton: View {
    let title: String
    var enabled = true
    var busy = false
    var dark = true
    var height: CGFloat = 54
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).font(.x(17 * height / 54, .heavy)).lineLimit(1).minimumScaleFactor(0.7).opacity(busy ? 0 : 1)
                if busy { StatusDots(color: dark ? X.paper : X.ink, running: true) }
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .foregroundStyle(enabled || busy ? (dark ? X.paper : X.ink) : X.muted)
            .background { if !enabled && !busy { WellShape(radius: height / 2) } }
        }
        .buttonStyle(DepthPress(radius: height / 2, ink: dark, small: false, flat: !enabled && !busy))
        .disabled(!enabled || busy)
    }
}

struct InviteKeypad: View {
    let se: Bool
    let k: CGFloat
    let key: (String) -> Void
    static let rows = ["ABCDEFGH", "JKMNPQRS", "TUVWXYZ<", "23456789"]

    var body: some View {
        let h: CGFloat = se ? (k > 1 ? 42 : 40) : 44 * k
        VStack(spacing: se ? 7 : 9) {
            ForEach(Self.rows, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(Array(row), id: \.self) { ch in
                        if ch == "<" {
                            Button { key("del") } label: {
                                XIcon(name: .delete, size: 20, color: X.ink).frame(maxWidth: 58).frame(height: h)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0xBCBAB2)).shadow(color: .black.opacity(0.25), radius: 0, y: 1))
                            }
                            .buttonStyle(KeyPress())
                            .accessibilityLabel("Delete")
                        } else {
                            Button { key(String(ch)) } label: {
                                Text(String(ch)).font(.x(se ? 20 : 21 * k, .medium)).foregroundStyle(X.ink)
                                    .frame(maxWidth: 46).frame(height: h)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0xFBFAF6)).shadow(color: .black.opacity(0.25), radius: 0, y: 1))
                            }
                            .buttonStyle(KeyPress())
                        }
                    }
                }
            }
        }
        .padding(.top, 8).padding(.horizontal, 4).padding(.bottom, se ? 6 : 0)
        .frame(maxWidth: .infinity)
        .background(Color(hex: 0xD4D2CA).ignoresSafeArea(edges: .bottom))
    }
}

struct KeyPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.06 : 0)
    }
}

struct InviteEntry: View {
    @Environment(AppModel.self) private var model
    let se: Bool
    let k: CGFloat
    let redeemed: (InvitePerson) -> Void
    let noInvite: () -> Void
    @State private var code = ""
    @State private var result: InviteCheck?
    @State private var checking = false
    @State private var redeeming = false
    @State private var task: Task<Void, Never>?

    var valid: InvitePerson? { if case .valid(let p) = result { p } else { nil } }
    var bad: Bool { result.flatMap(InviteText.error) != nil && result != .offline && result != .limited }

    var body: some View {
        VStack(spacing: 0) {
            Text("Invite code").font(.x(22 * k, .heavy)).tracking(-0.4).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24)
            boxes.padding(.top, 18).padding(.horizontal, 24)
            status.frame(height: 44 * k).padding(.horizontal, 24).padding(.top, 10)
            VStack(spacing: 6) {
                BusyButton(title: "Continue", enabled: valid != nil, busy: redeeming, height: 54 * k) { go() }
                Button(action: noInvite) {
                    Text("No invite yet").font(.x(16 * k, .bold)).foregroundStyle(X.muted).padding(.horizontal, 16).frame(height: 44 * k).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(redeeming)
            }
            .padding(.horizontal, 24).padding(.top, 8)
            Spacer(minLength: 8)
            InviteKeypad(se: se, k: k, key: key)
        }
        .sensoryFeedback(.error, trigger: bad)
        .onDisappear { task?.cancel() }
        #if DEBUG
        .onAppear { if let c = DebugScene.arg("-XInviteCode") { set(InviteCode.normalize(c)) } }
        #endif
    }

    var boxes: some View {
        let chars = Array(code)
        let h: CGFloat = (se ? 42 : 50) * k
        return HStack(spacing: 10) {
            ForEach(0..<2, id: \.self) { g in
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { j in
                        let i = g * 4 + j
                        Text(i < chars.count ? String(chars[i]) : "")
                            .font(.system(size: 24 * k, weight: .bold, design: .monospaced))
                            .foregroundStyle(valid != nil ? X.paper : bad ? X.down : X.ink)
                            .frame(maxWidth: 40 * k).frame(height: h)
                            .background {
                                if valid != nil { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.ink) } else { WellShape(radius: 12, fill: X.card) }
                            }
                            .overlay {
                                if i == chars.count && result == nil && !checking { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(X.ink, lineWidth: 2) }
                            }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Invite code " + InviteCode.format(code))
    }

    @ViewBuilder var status: some View {
        HStack(spacing: 10) {
            if checking || redeeming {
                StatusDots(running: true)
                Text("Checking").font(.x(16 * k, .bold)).lineLimit(1)
                Spacer(minLength: 0)
            } else if let p = valid {
                Text("Invited by").font(.x(16 * k, .semibold)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
                PersonAvatar(person: p)
                Text(InviteText.name(p)).font(.x(16 * k, .bold)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            } else if let r = result, let msg = InviteText.error(r) {
                StatusDots(color: X.down)
                Text(msg).font(.x(16 * k, .bold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                InviteChip(title: r == .offline || r == .limited ? "Retry" : "Clear", k: k) { r == .offline || r == .limited ? set(code) : set("") }
            } else {
                HStack(spacing: 5) {
                    ForEach(0..<8, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(i < code.count ? X.ink : X.dim).frame(width: 7, height: 7) }
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                InviteChip(title: "Paste", k: k) { set(InviteCode.normalize(UIPasteboard.general.string ?? "")) }
            }
        }
    }

    func key(_ k: String) {
        guard !checking, !redeeming else { return }
        if k == "del" { set(String(code.dropLast())) } else if code.count < InviteCode.length { set(code + k) } else if valid == nil { set(k) }
    }

    func set(_ c: String) {
        task?.cancel()
        code = c
        result = nil
        guard c.count == InviteCode.length else { checking = false; return }
        checking = true
        task = Task {
            let r = await model.checkInvite(c, redeem: false)
            guard !Task.isCancelled, code == c else { return }
            checking = false
            withAnimation(X.fade) { result = r }
        }
    }

    func go() {
        guard valid != nil, !redeeming else { return }
        redeeming = true
        let c = code
        Task {
            let r = await model.checkInvite(c, redeem: true)
            redeeming = false
            if case .valid(let p) = r { redeemed(p) } else { withAnimation(X.fade) { result = r } }
        }
    }
}

struct WaitlistStage: View {
    let email: String
    let se: Bool
    let k: CGFloat
    let back: () -> Void
    let listed: () -> Void
    let haveCode: () -> Void
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                BackButton(action: back).padding(.leading, -10)
                Text("No invite yet").font(.x(22 * k, .heavy)).tracking(-0.4).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            row(.mail, "Email") { Text(email).font(.x(16 * k, .bold)).lineLimit(1).truncationMode(.middle) }
            row(.link, "Waitlist") {
                Spacer(minLength: 0)
                InviteChip(title: host, k: k) { if let u = URL(string: "https://" + host) { UIApplication.shared.open(u) } }
            }
            Spacer(minLength: 8)
            Text(error ?? " ").font(.x(15, .bold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.7).frame(height: 24).opacity(error == nil ? 0 : 1)
            VStack(spacing: 6) {
                BusyButton(title: "Join the waitlist", enabled: !email.isEmpty, busy: busy, height: 54 * k) { join() }
                BusyButton(title: "I have a code", dark: false, height: 54 * k, action: haveCode)
            }
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, se ? 16 : 0)
        }
    }

    var host: String { AppConfig.waitlist?.host ?? "x.0xio.xyz" }

    func row<V: View>(_ icon: IconName, _ label: String, @ViewBuilder value: () -> V) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                XIcon(name: icon, size: 18, color: X.muted)
                Text(label).font(.x(16 * k, .semibold)).foregroundStyle(X.muted)
            }
            .fixedSize()
            Spacer(minLength: 0)
            value()
        }
        .padding(.horizontal, 16).frame(minHeight: 52 * k)
        .raised(18)
        .padding(.horizontal, 24).padding(.bottom, 10)
    }

    func join() {
        guard let w = AppConfig.waitlist, !busy else { error = InviteText.error(.offline); return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                switch try await w.join(email) {
                case .ok, .duplicate: listed()
                case .invalid: error = "Not a valid email"
                case .limited: error = InviteText.error(.limited)
                }
            } catch { self.error = InviteText.error(.offline) }
        }
    }
}

struct OnTheList: View {
    let email: String
    let se: Bool
    let k: CGFloat
    let enterCode: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            MarkView(size: 96)
            Text("On the list").font(.x(32 * k, .heavy)).tracking(-0.6).padding(.top, 18)
            HStack(spacing: 10) {
                Text("Email").font(.x(16 * k, .semibold)).foregroundStyle(X.muted).fixedSize()
                Text(email).font(.x(16 * k, .bold)).lineLimit(1).truncationMode(.middle)
            }
            .frame(minHeight: 52 * k).padding(.top, 8).padding(.horizontal, 24)
            Spacer()
            VStack(spacing: 10) {
                BusyButton(title: "Enter a code", dark: false, height: 54 * k, action: enterCode)
                Button {
                    if let u = URL(string: "https://" + (AppConfig.waitlist?.host ?? "x.0xio.xyz")) { UIApplication.shared.open(u) }
                } label: {
                    HStack(spacing: 8) {
                        XIcon(name: .link, size: 18, color: X.muted)
                        Text(AppConfig.waitlist?.host ?? "x.0xio.xyz").font(.x(17 * k, .bold))
                    }
                    .foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 44 * k).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24).padding(.bottom, se ? 16 : 34)
        }
    }
}
