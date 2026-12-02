import SwiftUI
import XKit

struct SignFlow: View {
    let action: MoneyAction
    var showBack = true
    let back: () -> Void
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var stage: Stage = .review
    @State private var step = 0
    @State private var frozen: Review?
    @State private var bound: Scope?
    @State private var error: String?
    @State private var asking = false

    enum Stage: Equatable { case review, face, sending, done }

    var body: some View {
        let r = frozen ?? model.quotes(for: action)?.review(action)
        ZStack {
            switch stage {
            case .review: review(r).transition(.opacity)
            case .face: VStack(spacing: 14) { FaceGlyph(size: 72); Text("Face ID").font(.x(26, .heavy)) }.padding(.bottom, 120).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            case .sending: sending(r).transition(.opacity)
            case .done: done(r).transition(.opacity)
            }
        }
        .animation(X.fade, value: stage)
        .interactiveDismissDisabled(stage == .face || stage == .sending)
        .onAppear {
            bound = model.scope
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-XDone") { frozen = model.quotes(for: action)?.review(action); stage = .done }
            #endif
        }
        .sensoryFeedback(.success, trigger: stage == .done)
        .sensoryFeedback(.error, trigger: error)
    }

    var practiceAction: Bool { model.usesPractice(action) }

    func review(_ r: Review?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showBack { BackButton(action: back).padding(.leading, -8).padding(.top, 20) } else { Color.clear.frame(height: 64) }
            HStack(spacing: 8) {
                Text(r?.title ?? "").font(.x(30, .heavy)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6)
                if practiceAction { PracticeMark(size: 18) }
                if action.onTestEngine { TestTag() }
            }
            .frame(height: 40).padding(.top, 10)
            ScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        ForEach(r?.rows ?? []) { row in InfoRow(label: row.label, value: row.value, accent: row.accent, height: 42, valueGivesWay: row.label == "To") }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .raised(X.r1)
                    if let vis = r?.onChain, !vis.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("On chain").font(.x(13, .heavy)).foregroundStyle(X.muted).frame(height: 36)
                            ForEach(vis) { v in
                                HStack {
                                    Text(v.label).font(.x(15, .semibold)).foregroundStyle(X.muted)
                                    Spacer()
                                    HStack(spacing: 8) {
                                        Quad(state: v.hidden ? .hiddenMark : .visibleMark, size: 5)
                                        Text(v.hidden ? "Hidden" : "Visible").font(.x(16, .bold)).foregroundStyle(v.hidden ? X.accent : X.ink)
                                    }
                                }
                                .frame(height: 36)
                            }
                        }
                        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 6)
                        .raised(X.r1)
                    }
                }
                .padding(.top, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 6) {
                let blocked = r?.block
                Text(blocked ?? error ?? " ").font(.x(15, .bold)).foregroundStyle(X.down).frame(height: 24).opacity(blocked == nil && error == nil ? 0 : 1).lineLimit(2).minimumScaleFactor(0.8)
                if blocked != nil {
                    Text(r?.verb ?? "").font(.x(17, .bold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
                        .accessibilityAddTraits(.isButton).accessibilityValue("Not available")
                } else {
                    SlideToConfirm(label: r?.verb ?? "") { confirm(r) }
                }
            }
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
    }

    func sending(_ r: Review?) -> some View {
        let steps = r?.steps ?? []
        return VStack(spacing: 14) {
            HStack(spacing: 14) {
                ForEach(0..<max(1, steps.count), id: \.self) { i in
                    Quad(state: step > i ? .done : step == i ? .now : .off, size: 7)
                }
            }
            Text(step < steps.count ? steps[step] : "").font(.x(26, .heavy)).tracking(-0.5).frame(height: 32).contentTransition(.opacity)
            Text(r?.subtitle ?? "").font(.x(16, .semibold)).foregroundStyle(X.muted).frame(height: 22)
        }
        .padding(.bottom, 120)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(X.fade, value: step)
    }

    func done(_ r: Review?) -> some View {
        VStack(spacing: 14) {
            Spacer()
            MarkView(size: 84).transition(.scale(scale: 0.4).combined(with: .opacity))
            HStack(spacing: 8) {
                Text(r?.done ?? "").font(.x(26, .heavy)).tracking(-0.5)
                if practiceAction { PracticeMark(size: 18) }
            }
            Text(r?.subtitle ?? "").font(.x(16, .semibold)).foregroundStyle(X.muted)
            Spacer()
            PrimaryButton(title: "Done", action: close).padding(.horizontal, 20).padding(.bottom, 24)
        }
        .overlay(alignment: .bottom) {
            if asking {
                AlertAsk { allow in
                    withAnimation(X.sheetMove) { asking = false }
                    Task { await model.alerts.answerAsk(allow: allow) }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task {
            guard opensRisk, model.alerts.shouldAsk else { return }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(X.sheetMove) { asking = true }
        }
    }

    var opensRisk: Bool {
        switch action {
        case .perp(_, _, _, _, .market, _), .borrow: true
        default: false
        }
    }

    func confirm(_ r: Review?) {
        guard let r else { return }
        if let c = model.quotes(for: action)?.check(action), c != .ok {
            error = CheckText.of(c)
            return
        }
        frozen = r
        error = nil
        stage = .face
        Task {
            let ok = await Biometrics.confirm(r.title)
            guard ok else {
                stage = .review
                error = "Not approved"
                return
            }
            stage = .sending
            step = 0
            do {
                try await model.submit(action, scope: bound) { s in step = s }
                stage = .done
            } catch let e as EngineError {
                stage = .review
                error = e == .unavailable ? "Not available yet" : CheckText.of(e.check)
            } catch ScopeError.changed {
                stage = .review
                error = "Wallet changed"
            } catch {
                stage = .review
                self.error = "Not sent"
            }
        }
    }
}

extension EngineError {
    var check: Check { if case .refused(let c) = self { return c } else { return .unsupported } }
}

enum CheckText {
    static func of(_ c: Check) -> String {
        switch c {
        case .ok: ""
        case .empty: "Enter an amount"
        case .notEnough(let s): "Not enough " + s
        case .overLimit: "Over your limit"
        case .unsupported: "Not available"
        }
    }
}

struct AlertAsk: View {
    let answer: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Alert me before liquidation").font(.x(17, .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { answer(false) } label: {
                    Text("Not now").font(.x(16, .semibold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 48).well(24)
                }
                .pressable()
                Button { answer(true) } label: {
                    Text("Allow").font(.x(16, .semibold)).foregroundStyle(X.paper).frame(maxWidth: .infinity).frame(height: 48)
                }
                .buttonStyle(DepthPress(radius: 24, ink: true, small: false))
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous).fill(X.raise).shadow(color: X.shadow.opacity(0.18), radius: 20, y: -10).ignoresSafeArea())
    }
}
