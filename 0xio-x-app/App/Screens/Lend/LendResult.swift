import SwiftUI
import XKit

struct LendResultView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let j = model.lend.job { page(j) } else { Color.clear }
    }

    func title(_ j: LendJob) -> String {
        let verb = j.side.title
        switch j.state {
        case .pending: return ["deposit": "Depositing", "withdraw": "Withdrawing", "borrow": "Borrowing", "repay": "Repaying"][j.side.rawValue] ?? verb
        case .confirmed: return ["deposit": "Deposited", "withdraw": "Withdrawn", "borrow": "Borrowed", "repay": "Repaid"][j.side.rawValue] ?? verb
        case .failed: return "Not " + (["deposit": "deposited", "withdraw": "withdrawn", "borrow": "borrowed", "repay": "repaid"][j.side.rawValue] ?? verb)
        case .notConfirmed: return "Not confirmed"
        }
    }

    func page(_ j: LendJob) -> some View {
        let quiet = j.state == .notConfirmed || { if case .failed = j.state { true } else { false } }()
        let digits = model.lend.reserve(j.reserve).map { LendFmt.digits($0, price: model.lend.price($0)) } ?? 2
        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                MarkView(size: 72).opacity(quiet ? 0.5 : 1)
                Text(title(j)).font(.x(.display)).tracking(-0.5).padding(.top, 14).contentTransition(.opacity)
                Text((j.all ? "All, about " : "") + Format.group(j.amount, digits: digits) + " " + j.symbol).font(.x(.body, .regular)).foregroundStyle(X.muted).padding(.top, 6)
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
                        note(why == .onChain ? "It failed on Solana. Only the network fee was spent." : "Nothing was spent.")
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
                    plain("Close") { finish() }
                case .confirmed:
                    InkKey(title: "Done") { finish() }
                    if let s = j.signature, let chain = model.lend.chain, let u = PredictNetwork.explorer(s, chain: chain) { plain("View on Solscan") { UIApplication.shared.open(u) } }
                case .notConfirmed:
                    InkKey(title: "Done") { finish() }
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

    func finish() {
        model.lend.job = nil
        withAnimation(X.sheetMove) { model.pushes.removeAll { $0 == .lendResult } }
    }

    func retry(_ j: LendJob) {
        finish()
        model.sheet = .lend(j.side, j.reserve)
    }
}
