import SwiftUI
import XKit

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var stage: Stage = .start
    @State private var email = ""
    @State private var code = ""
    @State private var codeError: CodeError?
    @State private var verifying = 0
    @State private var resendAt = Date()
    @State private var shake = 0
    @State private var steps: [String] = []
    @State private var stepIndex = 0
    @State private var busy = false
    @State private var failure: String?
    @State private var pending: AuthSession?
    @State private var full: CGFloat = 852
    @State private var bottomInset: CGFloat = 34

    enum Stage: Equatable { case start, email, code(String), invite(AuthSession), waitlist(AuthSession), listed(AuthSession), passkeyOffer, making }
    enum CodeError: Equatable { case wrong, expired }

    var body: some View {
        ZStack {
            X.paper.ignoresSafeArea()
            if stage == .making {
                MakingWallet(steps: steps, index: stepIndex, series: model.feed?.series["SOL"] ?? []).transition(.opacity)
            } else if case .listed(let s) = stage {
                OnTheList(email: s.email, se: se, k: k, enterCode: { withAnimation(X.fade) { stage = .invite(s) } }).transition(.opacity)
            } else if stage == .passkeyOffer {
                PasskeyOffer(email: pending?.email ?? "", busy: busy, create: { createPasskey() }, skip: { finishPending() }).transition(.opacity)
            } else {
                start.ignoresSafeArea(.keyboard)
                if stage != .start {
                    Color(hex: 0x14120E).opacity(0.30).ignoresSafeArea()
                        .onTapGesture { dismissSheet() }
                        .transition(.opacity)
                    VStack {
                        Spacer()
                        popup
                    }
                    .transition(.move(edge: .bottom))
                }
            }
        }
        .animation(X.sheetMove, value: stage)
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.safeAreaInsets.bottom, height: $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom) } action: { v in
            full = v.height
            bottomInset = v.width
        }
        .onChange(of: model.gateSession) { _, g in if let g { stage = .invite(g) } }
        .onAppear {
            if let g = model.gateSession { stage = .invite(g) }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-XAuthError") { failure = AuthFailure.unreachable.message }
            if args.contains("email") { email = "nara@0x"; stage = .email }
            if args.contains("code") { email = MockAuthService.email; stage = .code(MockAuthService.email) }
            let gate = AuthSession(userID: "debug", method: .email, email: MockAuthService.email, displayName: "Nara", existingAddress: nil)
            if args.contains("invite") { stage = .invite(gate) }
            if args.contains("waitlist") { stage = .waitlist(gate) }
            if args.contains("listed") { stage = .listed(gate) }
            if args.contains("passkey") { pending = AuthSession(userID: "debug", method: .email, email: MockAuthService.email, displayName: "Nara", existingAddress: nil); stage = .passkeyOffer }
            #endif
        }
    }

    @ViewBuilder var popup: some View {
        VStack(spacing: 0) {
            Capsule().fill(X.dim).frame(width: 36, height: 5).padding(.top, 8).padding(.bottom, 14)
            switch stage {
            case .invite(let s):
                InviteEntry(session: s, se: se, k: k, redeemed: { _ in Task { await afterInvite(s) } }, noInvite: { withAnimation(X.fade) { stage = .waitlist(s) } })
                    .frame(height: Geo.length(full - (se ? 112 : 172) - bottomInset - 27))
                    .transition(.opacity)
            case .waitlist(let s):
                WaitlistStage(email: s.email, se: se, k: k, back: { withAnimation(X.fade) { stage = .invite(s) } }, listed: { withAnimation(X.fade) { stage = .listed(s) } }, haveCode: { withAnimation(X.fade) { stage = .invite(s) } })
                    .frame(height: Geo.length(full - (se ? 112 : 172) - bottomInset - 27))
                    .edgeSwipeBack(enabled: true) { withAnimation(X.fade) { stage = .invite(s) } }
                    .transition(.opacity)
            case .code(let c):
                CodeEntry(contact: c, code: $code, error: codeError, verifying: verifying, resendAt: resendAt, shake: shake, back: { backToEmail() }, resend: { send(c) }, submit: { verify(c) })
                    .edgeSwipeBack(enabled: verifying == 0) { backToEmail() }
                    .transition(.opacity)
            default:
                VStack(spacing: 0) {
                    entry(title: "Your email", text: $email, keyboard: .emailAddress, content: .emailAddress, ok: Self.validEmail(email)) { send(email) }
                    altRow
                }
                .transition(.opacity)
            }
        }
        .padding(.bottom, gated ? 0 : 16)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous).fill(X.sheet)
                .shadow(color: X.shadow.opacity(0.22), radius: 25, y: -10)
                .ignoresSafeArea(edges: .bottom)
        }
        .gesture(DragGesture().onEnded { v in if v.translation.height > 80 { dismissSheet() } })
    }

    var se: Bool { full < 700 }
    var signInOff: Bool { model.auth is UnavailableAuthService }
    var k: CGFloat { typeSize.isAccessibilitySize ? 1.24 : 1 }

    var gated: Bool {
        switch stage { case .invite, .waitlist: true; default: false }
    }

    func dismissSheet() {
        let wasGated = gated
        withAnimation(X.sheetMove) { stage = .start; failure = nil }
        if wasGated {
            model.gateSession = nil
            Task { await model.auth.logout() }
        }
    }

    func afterSignIn(_ s: AuthSession, offerPasskey: Bool) async {
        if await model.needsInvite(s.userID) {
            withAnimation(X.fade) { stage = .invite(s) }
            return
        }
        await afterInvite(s, offerPasskey: offerPasskey)
    }

    func afterInvite(_ s: AuthSession, offerPasskey: Bool? = nil) async {
        model.gateSession = nil
        if offerPasskey ?? (s.method == .email), !(await model.auth.hasPasskey()) {
            pending = s
            withAnimation(X.fade) { stage = .passkeyOffer }
        } else {
            await make(s)
        }
    }

    static func validEmail(_ s: String) -> Bool { s.range(of: #"^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil }

    var start: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top, full = geo.size.height + top + geo.safeAreaInsets.bottom
            let se = full < 700, wide = geo.size.width > 420, xl = typeSize.isAccessibilitySize
            let chartTop: CGFloat = se ? 128 : wide ? 200 : 176
            let chartBottom: CGFloat = se ? (xl ? 212 : 194) : wide ? 280 : 256
            let buttonBottom: CGFloat = se ? 28 : 76, buttonH: CGFloat = se ? 44 : 48
            let headSize: CGFloat = (se ? 30 : 34) + (xl ? 2 : 0)
            let status = !model.online ? "Offline" : signInOff ? AuthFailure.notSetUp.message : failure ?? ""
            ZStack(alignment: .topLeading) {
                Lockup(height: 44)
                    .frame(width: geo.size.width)
                    .offset(y: (se ? 72 : 104) - top)
                TrendChart(compact: se)
                    .frame(width: Geo.length(geo.size.width - 48), height: Geo.length(full - chartTop - chartBottom))
                    .offset(x: 24, y: chartTop - top)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Every market.")
                    (Text("Privately ").foregroundColor(Color(hex: 0xA9A79F)) + Text("yours."))
                }
                .font(.x(.display)).tracking(-0.6)
                .lineSpacing(headSize * 0.1)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: Geo.length(geo.size.width - 48), alignment: .leading)
                .frame(height: Geo.length(full - (se ? 92 : 148) - top), alignment: .bottom)
                .offset(x: 24)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(model.online ? X.down : X.muted).frame(width: 8, height: 8)
                    Text(status).font(.x(.body)).foregroundStyle(model.online ? X.down : X.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(width: geo.size.width, height: 22)
                .offset(y: full - buttonBottom - buttonH - 23 - top)
                .opacity(status.isEmpty ? 0 : 1)
                Button { withAnimation(X.sheetMove) { stage = .email } } label: {
                    Text("Continue").font(.x(.title, .semibold))
                        .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: buttonH).foregroundStyle(X.paper)
                }
                .buttonStyle(DepthPress(radius: 24, ink: true, small: false))
                .frame(width: Geo.length(geo.size.width - 48))
                .offset(x: 24, y: full - buttonBottom - buttonH - top)
                .opacity(model.online && !busy && !signInOff ? 1 : 0.4)
                .allowsHitTesting(model.online && !busy && !signInOff)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    var altRow: some View {
        VStack(spacing: 4) {
            Text("or").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 28).padding(.top, 4)
            HStack(spacing: 8) {
                if AppConfig.googleSignIn {
                    Button { oauth(.google) } label: { GoogleG().frame(width: 22, height: 22).frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: 48) }
                        .buttonStyle(DepthPress(radius: 24))
                        .accessibilityLabel("Sign in with Google")
                }
                Button { oauth(.apple) } label: { Image(systemName: "apple.logo").font(.system(size: 22, weight: .medium)).foregroundStyle(.black).frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: 48) }
                    .buttonStyle(DepthPress(radius: 24))
                    .accessibilityLabel("Sign in with Apple")
                Button { passkey() } label: { XIcon(name: .passkey, size: 22, color: X.muted).frame(width: 48, height: 48) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sign in with passkey")
            }
        }
        .padding(.horizontal, 20)
        .opacity(busy ? 0.5 : 1)
        .allowsHitTesting(!busy)
    }

    func entry(title: String, text: Binding<String>, keyboard: UIKeyboardType, content: UITextContentType, ok: Bool, go: @escaping () -> Void) -> some View {
        EntryStage(title: title, text: text, keyboard: keyboard, content: content, ok: ok, busy: busy, error: failure, back: { withAnimation(X.fade) { stage = .start; failure = nil } }, go: go)
    }

    func send(_ contact: String) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                try await model.auth.sendCode(to: contact.trimmingCharacters(in: .whitespaces))
                resendAt = Date().addingTimeInterval(TimeInterval(model.catalog?.codeSeconds ?? 30))
                code = ""
                codeError = nil
                verifying = 0
                withAnimation(X.fade) { stage = .code(contact) }
            } catch let e as AuthError {
                failure = Self.message(e)
            } catch { failure = AuthFailure.tryAgain.message }
        }
    }

    func verify(_ contact: String) {
        guard verifying == 0 else { return }
        verifying = 1
        Task {
            do {
                let session = try await model.auth.verify(code: code, email: contact)
                verifying = 3
                try? await Task.sleep(for: .milliseconds(250))
                await afterSignIn(session, offerPasskey: true)
            } catch let e as AuthError {
                verifying = 0
                codeError = e == .codeExpired ? .expired : .wrong
                shake += 1
                try? await Task.sleep(for: .milliseconds(650))
                code = ""
            } catch {
                verifying = 0
                codeError = .wrong
                shake += 1
            }
        }
    }

    func oauth(_ m: LoginMethod) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                let s = try await model.auth.oauth(m)
                await afterSignIn(s, offerPasskey: false)
            } catch let e as AuthError {
                if e != .cancelled { failure = Self.message(e) }
            } catch { failure = AuthFailure.tryAgain.message }
        }
    }

    func backToEmail() {
        withAnimation(X.fade) { stage = .email; code = ""; codeError = nil; verifying = 0 }
    }

    func passkey() {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                let s: AuthSession
                do { s = try await model.auth.passkeyLogin() } catch AuthError.noPasskey { s = try await model.auth.passkeySignup() }
                await afterSignIn(s, offerPasskey: false)
            } catch let e as AuthError {
                if e != .cancelled { failure = Self.message(e) }
            } catch { failure = AuthFailure.tryAgain.message }
        }
    }

    func createPasskey() {
        guard !busy, let s = pending else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await model.auth.linkPasskey(displayName: s.email) } catch let e as AuthError where e != .cancelled { failure = Self.message(e) } catch {}
            finishPending()
        }
    }

    func finishPending() {
        guard let s = pending else { return }
        pending = nil
        Task { await make(s) }
    }

    func make(_ s: AuthSession) async {
        let fresh = s.existingAddress == nil
        steps = fresh ? ["Signed in", "Wallet created in a secure enclave", "Face ID set", "Solana account ready"] : ["Signed in", "Wallet found", "Face ID set"]
        stepIndex = 1
        withAnimation(X.fade) { stage = .making }
        try? await Task.sleep(for: .milliseconds(600))
        stepIndex = 2
        do {
            let u = try await model.auth.prepareWallet(s)
            withAnimation(X.fade) { stepIndex = 3 }
            _ = Biometrics.available
            try? await Task.sleep(for: .milliseconds(1100))
            if fresh {
                stepIndex = 4
                try? await Task.sleep(for: .milliseconds(700))
            }
            stepIndex = steps.count + 1
            try? await Task.sleep(for: .milliseconds(500))
            await model.signedIn(u)
            stage = .start
        } catch let e as AuthError {
            failure = Self.message(e)
            withAnimation(X.fade) { stage = .start }
        } catch {
            failure = AuthFailure.tryAgain.message
            withAnimation(X.fade) { stage = .start }
        }
    }

    static func message(_ e: AuthError) -> String { e.message }
}

struct GoogleG: View {
    var body: some View {
        let box = BrandGeometry.Box(x: 0, y: 0, width: 24, height: 24)
        ZStack {
            SVGShape(paths: ["M23 12.3c0-.8-.1-1.6-.2-2.3H12v4.4h6.2a5.3 5.3 0 0 1-2.3 3.5v2.9h3.7c2.2-2 3.4-5 3.4-8.5z"], box: box, evenOdd: false).fill(Color(hex: 0x4285F4))
            SVGShape(paths: ["M12 23.5c3.1 0 5.7-1 7.6-2.8l-3.7-2.9c-1 .7-2.3 1.1-3.9 1.1-3 0-5.5-2-6.4-4.7H1.8v3A11.5 11.5 0 0 0 12 23.5z"], box: box, evenOdd: false).fill(Color(hex: 0x34A853))
            SVGShape(paths: ["M5.6 14.2a6.9 6.9 0 0 1 0-4.4v-3H1.8a11.5 11.5 0 0 0 0 10.4z"], box: box, evenOdd: false).fill(Color(hex: 0xFBBC05))
            SVGShape(paths: ["M12 5.1c1.7 0 3.2.6 4.4 1.7l3.3-3.3A11.5 11.5 0 0 0 1.8 6.8l3.8 3c.9-2.7 3.4-4.7 6.4-4.7z"], box: box, evenOdd: false).fill(Color(hex: 0xEA4335))
        }
        .accessibilityHidden(true)
    }
}
