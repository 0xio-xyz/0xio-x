import SwiftUI
import XKit

struct LoadingDots: View {
    @State private var on = 0
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3).fill(on == i ? X.ink : X.dim).frame(width: 6, height: 6)
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(X.fade) { on = (on + 1) % 3 }
            }
        }
        .accessibilityHidden(true)
    }
}

struct PredictResultView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.predict
        if let j = store.job ?? store.world.job { page(j, store) } else { Color.clear }
    }

    func title(_ j: PredictJob) -> String {
        let w: (String, String, String) = switch j.action {
        case .buy: ("Buying", "Bought", "Not bought")
        case .sell: ("Selling", "Sold", "Not sold")
        case .switchSide: ("Switching", "Switched", "Not switched")
        case .redeem: ("Redeeming", "Redeemed", "Not redeemed")
        case .claim: ("Claiming", "Claimed", "Not claimed")
        }
        switch j.state {
        case .pending: return w.0
        case .confirmed: return w.1
        case .failed: return w.2
        case .notConfirmed: return "Not confirmed"
        }
    }

    func summary(_ j: PredictJob) -> String {
        switch j.action {
        case .buy: PredictFormat.shares(j.amount) + " " + j.side.label + " shares"
        case .switchSide: PredictFormat.shares(j.amount) + " " + (j.side == .yes ? Outcome.no : .yes).label + " shares"
        default: PredictFormat.usdc(j.amount) + (j.world ? " CASH" : " USDC")
        }
    }

    func page(_ j: PredictJob, _ store: PredictStore) -> some View {
        let quiet = j.state == .notConfirmed || { if case .failed = j.state { true } else { false } }()
        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                MarkView(size: 72).opacity(quiet ? 0.5 : 1)
                Text(title(j)).font(.x(.display)).tracking(-0.5).padding(.top, 14).contentTransition(.opacity)
                Text(summary(j))
                    .font(.x(.body, .regular)).foregroundStyle(X.muted).padding(.top, 6)
                Group {
                    switch j.state {
                    case .pending:
                        HStack(spacing: 12) { Text("Confirming on Solana"); LoadingDots() }
                            .font(.x(.body)).foregroundStyle(X.muted)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.card))
                    case .confirmed(let s):
                        Text("Confirmed in \(s) s").font(.x(.body)).foregroundStyle(X.paper)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.ink))
                    case .failed(let why):
                        note(why == .slippage ? "The price moved past your minimum. Nothing was spent." : why == .onChain ? "It failed on Solana. Only the network fee was spent." : "Nothing was spent.")
                    case .notConfirmed:
                        note("Could not check whether this went through. Check your positions before trying again.")
                    }
                }
                .frame(height: 64, alignment: .top)
                .padding(.top, 22)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                switch j.state {
                case .pending: Color.clear.frame(height: 44)
                case .failed:
                    InkKey(title: "Try again") { retry(j) }
                    plain("Close") { finish(j) }
                case .confirmed:
                    InkKey(title: "Done") { finish(j) }
                    if let s = j.signature, let chain = j.world ? "mainnet" : store.chain, let u = PredictNetwork.explorer(s, chain: chain) { plain("View on Solscan") { UIApplication.shared.open(u) } }
                case .notConfirmed:
                    InkKey(title: "Done") { finish(j) }
                }
            }
            .frame(height: 104, alignment: .top)
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .animation(X.fade, value: j.state)
        .background(X.paper)
        .sensoryFeedback(.success, trigger: { if case .confirmed = j.state { true } else { false } }())
    }

    func note(_ t: String) -> some View {
        Text(t).font(.x(.value, .regular)).foregroundStyle(X.down).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
    }

    func plain(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(t).font(.x(.body)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 44) }.pressable(0.97)
    }

    func finish(_ j: PredictJob) {
        if j.world {
            model.predict.world.job = nil
            model.closePredictResult(claim: true, market: j.market)
            return
        }
        model.predict.job = nil
        model.closePredictResult(claim: j.action != .buy, market: j.market)
    }

    func retry(_ j: PredictJob) {
        if j.world {
            let w = model.predict.world
            w.job = nil
            model.closePredictResult(claim: true, market: j.market)
            guard var d = w.draft, d.ticker == j.market else { return }
            d.reviewing = true
            w.draft = d
            model.sheet = .worldTrade(d.ticker, d.kind, d.side)
            return
        }
        model.predict.job = nil
        model.closePredictResult(claim: true, market: j.market)
        switch j.action {
        case .claim: model.sheet = .predictClaim(j.market)
        case .redeem: model.sheet = .predictRedeem(j.market)
        default:
            guard var d = model.predict.draft else { return }
            d.reviewing = true
            model.predict.draft = d
            model.sheet = j.action == .buy ? .predict(j.market, j.side) : .predictTrade(j.market, j.action, j.side)
        }
    }
}
