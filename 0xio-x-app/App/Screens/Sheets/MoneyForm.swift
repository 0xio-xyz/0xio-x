import SwiftUI
import XKit

struct MoneyForm<Header: View, Slot1: View, Sub: View, Slot2: View, Info: View>: View {
    let amount: String
    let amountEmpty: Bool
    var allowDot = true
    var slot2Height: CGFloat = 44
    var infoRows = 3
    let button: String
    let enabled: Bool
    let key: (String) -> Void
    let go: () -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let slot1: () -> Slot1
    @ViewBuilder let sub: () -> Sub
    @ViewBuilder let slot2: () -> Slot2
    @ViewBuilder let info: (_ rowHeight: CGFloat) -> Info

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 720
            let rowH: CGFloat = compact ? 32 : 40
            let fixed: CGFloat = (compact ? 470 : 560) + slot2Height - 44 - rowH * CGFloat(3 - infoRows)
            let keyH = min(56, max(38, (geo.size.height - fixed) / 4 - 6))
            VStack(spacing: 0) {
                header().frame(height: 44).padding(.top, compact ? 22 : 26)
                slot1().frame(height: 44).padding(.top, compact ? 8 : 14)
                Text(amount)
                    .font(.x(54, .heavy)).tracking(-1.6).monospacedDigit()
                    .foregroundStyle(amountEmpty ? X.dim : X.ink)
                    .lineLimit(1).minimumScaleFactor(0.45)
                    .contentTransition(.numericText())
                    .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.3), value: amount)
                    .frame(height: compact ? 60 : 72)
                    .padding(.top, compact ? 6 : 18)
                sub().frame(height: 32).padding(.top, 4)
                slot2().frame(height: slot2Height).padding(.top, compact ? 6 : 12)
                info(rowH).frame(height: rowH * CGFloat(infoRows)).padding(.top, compact ? 4 : 12)
                Spacer(minLength: 4)
                Keypad(allowDot: allowDot, keyHeight: keyH, press: key).padding(.horizontal, -4)
                PrimaryButton(title: button, enabled: enabled, action: go).padding(.top, 8).padding(.bottom, compact ? 12 : 24)
            }
            .padding(.horizontal, 20)
        }
    }
}

struct SubLine: View {
    let text: String
    var max: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.x(14, .semibold)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            if let max {
                Button(action: max) {
                    Text("Max").font(.x(13, .heavy)).foregroundStyle(X.ink).padding(.horizontal, 10).frame(height: 28)
                }
                .buttonStyle(DepthPress(radius: 14))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct PillRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(.x(15, .semibold)).foregroundStyle(X.muted)
            Spacer()
            Rolling(text: value, font: .x(16, .bold))
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .raised(22, small: true)
    }
}

struct SheetHost: View {
    let route: SheetRoute
    @Environment(AppModel.self) private var model
    @State private var review: MoneyAction?

    var body: some View {
        ZStack {
            X.sheet.ignoresSafeArea()
            if let a = review {
                SignFlow(action: a, back: { withAnimation(X.fade) { review = nil } }, close: { model.sheet = nil }).transition(.opacity)
            } else {
                form.transition(.opacity)
            }
        }
        .animation(X.fade, value: review != nil)
    }

    @ViewBuilder var form: some View {
        switch route {
        case .chooser(let s): ChooserSheet(symbol: s)
        case .spot(let s, let side): SpotForm(symbol: s, initial: side) { review = $0 }
        case .lend(let k, let s): LendSheet(side: k, symbol: s) { review = $0 }
        case .deposit(let s, let c): LendSheet(side: .deposit, symbol: s, collateral: c) { review = $0 }
        case .collateralPick(let s): CollateralPick(symbol: s)
        case .cash: if AppConfig.onRampLive { CashForm { review = $0 } } else { CashSoon(title: "Add cash") }
        case .cashOut: if AppConfig.onRampLive { CashOutForm { review = $0 } } else { CashSoon(title: "Cash out") }
        case .shield(let k, let s): ShieldForm(initialKind: k, initialSymbol: s) { review = $0 }
        case .confirm(let a): SignFlow(action: a, showBack: false, back: {}, close: { model.sheet = nil })
        case .margin(let id): MarginSheet(positionID: id) { model.sheet = .confirm($0) }
        case .predict(let m, let o): PredictBuyForm(market: m, initial: o) { review = $0 }
        }
    }
}

struct CashSoon: View {
    let title: String
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.x(21, .heavy)).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).padding(.top, 22)
            VStack(spacing: 16) {
                MarkView(size: 72)
                Text("Coming soon").font(.x(20, .bold))
            }
            .padding(.top, 28)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }
}
