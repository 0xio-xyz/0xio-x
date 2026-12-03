import SwiftUI
import XKit

struct LendSheet: View {
    let side: LendSide
    let key: String
    @Environment(AppModel.self) private var model
    @State private var amount = 0.0
    @State private var typed = ""
    @State private var keypad = false
    @State private var max = false
    @State private var reviewing = false
    @State private var prepared: PreparedLend?
    @State private var problem: String?
    @State private var bound: Scope?

    var store: LendStore { model.lend }

    var body: some View {
        Group {
            if reviewing { review.transition(.opacity) } else { form.transition(.opacity) }
        }
        .animation(X.fade, value: reviewing)
        .onAppear { bound = model.scope }
        #if DEBUG
        .task {
            guard let a = DebugScene.arg("-XAmount").flatMap(Double.init) else { return }
            for _ in 0..<40 where store.reserve(key) == nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard let r = store.reserve(key) else { return }
            set(a, r)
            reviewing = ProcessInfo.processInfo.arguments.contains("-XReview")
        }
        #endif
    }

    @ViewBuilder var form: some View {
        if let r = store.reserve(key) {
            let k = r.name, price = store.price(r), digits = LendFmt.digits(r, price: price)
            let cap = store.capacity(side, r)
            let capLabel = switch side { case .deposit: "Wallet"; case .withdraw: "Withdrawable"; case .borrow: "Available to borrow"; case .repay: "Owed" }
            let after = store.position.after(side, r, amount: amount, price: price)
            let showH = side == .borrow || side == .repay || (side == .withdraw && store.position.health != nil)
            let blocked = KaminoPosition.sameAssetBlocked(side, reserve: r.address, position: store.position)
            let fits = store.fits(side, r)
            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(side.title + " " + k).font(.x(22, .heavy)).lineLimit(1).padding(.top, 30)
                    line(capLabel, LendFmt.q(side == .repay ? store.position.borrow(r.address) : side == .deposit ? store.wallet(r) : cap, k))
                    if side == .deposit && store.wallet(r) <= 0 {
                        PrimaryButton(title: "Add cash", height: 52) { model.sheet = .cash }
                    } else {
                        HStack(spacing: 8) {
                            Button { typed = ""; withAnimation(X.sheetMove) { keypad = true } } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(Format.group(amount, digits: digits)).font(.x(24, .heavy)).foregroundStyle(amount > 0 ? X.ink : X.muted).monospacedDigit()
                                    Text(k).font(.x(17, .bold))
                                    Spacer(minLength: 4)
                                    Text(Format.usd(amount * price)).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail).padding(.trailing, 4)
                                }
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Amount " + Format.group(amount, digits: digits) + " " + k)
                            Button { set(cap, r, max: true) } label: {
                                Text("Max").font(.x(15, .heavy)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 44)
                            }
                            .buttonStyle(DepthPress(radius: 14))
                            .fixedSize()
                        }
                        .padding(.leading, 16).padding(.trailing, 8)
                        .frame(height: 60)
                        .well(18)
                        let f = cap > 0 ? min(1, amount / cap) : 0
                        DotBar(label: "Amount", value: "\(Int((f * 100).rounded()))%", fraction: f,
                               color: side == .deposit || side == .repay ? X.upDot : X.downDot,
                               ends: ("0%", "100%"), stops: [0.25, 0.5, 0.75], heavy: true) { set($0 * cap, r, max: $0 >= 1) } adjust: { up in
                            let next = ((f + (up ? 0.25 : -0.25)) * 4).rounded() / 4
                            set(next * cap, r, max: next >= 1)
                        }
                        if showH {
                            let a = after.health
                            line("Health after", LendFmt.h(a), color: a != nil && a! < 1.2 ? X.down : X.ink)
                        }
                        Text(blocked ? (side == .borrow ? "Withdraw your " + k + " deposit to borrow " + k : "Repay your " + k + " borrow to deposit " + k) : fits ? " " : "Too many assets in this position for one transaction")
                            .font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8).frame(height: 20)
                        PrimaryButton(title: "Review " + side.rawValue, enabled: amount > 0 && !blocked && fits && amount <= cap * 1.000001, height: 52) {
                            prepared = nil
                            problem = nil
                            reviewing = true
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                if keypad {
                    Color.black.opacity(0.3).ignoresSafeArea().onTapGesture { withAnimation(X.sheetMove) { keypad = false } }
                    VStack(spacing: 10) {
                        Text("Amount in " + k).font(.x(17, .bold)).foregroundStyle(X.muted).padding(.top, 22)
                        Text(typed.isEmpty ? "0" : typed).font(.x(54, .heavy)).tracking(-1.6).foregroundStyle(typed.isEmpty ? X.muted : X.ink)
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(height: 72)
                        Keypad(allowDot: true, keyHeight: 52) { key in
                            typed = AmountInput.press(key, to: typed, maxDecimals: digits)
                            set(AmountInput.value(typed), r, keepTyped: true)
                        }
                        PrimaryButton(title: "Done", height: 52) { withAnimation(X.sheetMove) { keypad = false } }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 38, topTrailingRadius: 38, style: .continuous).fill(X.sheet).ignoresSafeArea())
                    .transition(.move(edge: .bottom))
                }
            }
        } else {
            VStack(spacing: 0) {
                SheetTitle(text: side.title)
                Text(store.loaded ? "Lend unavailable" : " ").font(.x(15, .semibold)).foregroundStyle(X.muted)
                Spacer(minLength: 0)
            }
        }
    }

    func set(_ v: Double, _ r: KaminoReserve, keepTyped: Bool = false, max isMax: Bool = false) {
        let cap = store.capacity(side, r)
        let m = pow(10, Double(LendFmt.digits(r, price: store.price(r))))
        amount = isMax ? cap : (Swift.max(0, Swift.min(cap, v)) * m).rounded(.down) / m
        max = isMax && cap > 0
        if !keepTyped { typed = "" }
    }

    func line(_ l: String, _ v: String, color: Color = X.ink) -> some View {
        HStack(spacing: 10) {
            Text(l).foregroundStyle(X.muted).lineLimit(1)
            Spacer(minLength: 0)
            Text(v).font(.x(15, .heavy)).foregroundStyle(color).lineLimit(1).fixedSize().monospacedDigit()
        }
        .font(.x(15, .semibold))
        .frame(minHeight: 28)
    }

    var review: some View {
        let r = store.reserve(key), rv = prepared?.review, k = r?.name ?? ""
        let digits = r.map { LendFmt.digits($0, price: store.price($0)) } ?? 2
        let shown = prepared?.shown ?? amount
        let all = rv?.amount == .all
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                SheetTitle(text: "Review " + side.rawValue)
                BackButton { reviewing = false }.padding(.leading, -8).padding(.top, 18)
            }
            KVCard {
                KVRow(side.title, (all ? "All, about " : "") + Format.group(shown, digits: digits) + " " + k)
                if side == .withdraw { KVRow("Collateral tokens", rv.map { if case .exact(let c) = $0.amount { Format.group(Double(c), digits: 0) } else { "All" } } ?? " ") }
                if side == .borrow || side == .repay || store.position.health != nil { KVRow("Health after", rv.map { LendFmt.h($0.healthAfter) } ?? " ") }
                KVRow("Network fee", PredictFormat.sol(PredictCosts.signatureFee) + " SOL")
                KVRow("Account setup", rv.map { PredictFormat.sol($0.rent) + " SOL" } ?? " ")
                KVRow("Reserve", PredictFormat.mid(rv?.reserve ?? r?.id ?? ""), mono: true)
                KVRow("Market", PredictFormat.mid(rv?.market ?? r?.market.base58 ?? ""), mono: true)
                KVRow("Program", PredictFormat.mid(rv?.program ?? KaminoProgram.id.base58), mono: true)
                KVRow("Network", store.networkLabel)
            }
            .opacity(prepared == nil && problem == nil ? 0.5 : 1)
            .animation(X.fade, value: prepared != nil)
            Text(problem ?? " ").font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8).frame(height: 26).padding(.top, 14)
            Spacer(minLength: 0)
            ZStack {
                if prepared != nil, problem == nil {
                    SlideToConfirm(label: "Slide to " + side.rawValue) { confirm() }.transition(.opacity)
                } else {
                    Text("Slide to " + side.rawValue).font(.x(17, .bold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
                }
            }
            .frame(height: 64)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 16)
        .task { await prepare() }
    }

    func prepare() async {
        do {
            prepared = try await store.prepare(side, key: key, value: amount, max: max)
            problem = nil
        } catch let e as LendPrepareError {
            problem = LendProblem.of(e)
        } catch {
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        guard let p = prepared else { return }
        Task {
            guard await Biometrics.confirm(side.title + " " + p.review.symbol) else { problem = "Not approved"; return }
            guard model.scope == bound else { problem = "Wallet changed"; return }
            model.sheet = nil
            model.openLendResult()
            await store.submit(p, bound: bound)
        }
    }
}

enum LendProblem {
    static func of(_ e: LendPrepareError) -> String {
        switch e {
        case .unavailable: "Lend unavailable"
        case .blocked: "Lend is not available in your region"
        case .sameAsset: "Not allowed with the same asset"
        case .overLimit: "Over your limit"
        case .notEnough(let s): "Not enough " + s
        case .notEnoughSOL: "Not enough SOL for the fee and accounts"
        case .tooLarge: "Too many assets in this position for one transaction"
        }
    }
}

struct CollateralPick: View {
    let key: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.lend, target = store.reserve(key)
        let wal = store.reserves.filter { $0.address != target?.address && $0.canBeCollateral && store.wallet($0) > 0 && store.position.borrow($0.address) <= 1e-12 }
        VStack(alignment: .leading, spacing: 12) {
            Text("Collateral for " + (target?.name ?? key)).font(.x(22, .heavy)).lineLimit(1).padding(.top, 30)
            if wal.isEmpty {
                PrimaryButton(title: "Add cash", height: 52) { model.sheet = .cash }
            } else {
                VStack(spacing: 0) {
                    ForEach(wal) { r in
                        row("Deposit " + r.name, LendFmt.q(store.wallet(r), r.name)) { model.sheet = .lend(.deposit, r.id) }
                    }
                }
                .padding(.vertical, 4).raised(20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    func row(_ l: String, _ v: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Text(l).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(v).font(.x(17, .heavy)).foregroundStyle(X.ink).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }
}
