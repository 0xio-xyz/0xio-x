import SwiftUI
import XKit

struct TradeAlerts: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let l = model.liveCenter.levels
        VStack(alignment: .leading, spacing: 10) {
            card(on: l.lend, title: "Lend", set: { v in model.liveCenter.update { $0.lend = v } }) {
                level(.healthWarn, l, on: l.lend)
                level(.healthCritical, l, on: l.lend)
                Toggle(isOn: Binding(get: { l.rate }, set: { v in withAnimation(X.fade) { model.liveCenter.update { $0.rate = v } } })) {
                    Text("Earn rate changes").font(.x(.body, .regular)).foregroundStyle(X.muted).lineLimit(1)
                }
                .tint(X.accent)
                .frame(height: 32)
                .disabled(!l.lend)
                .opacity(l.lend ? 1 : 0.4)
                level(.rateMove, l, on: l.lend && l.rate)
            }
            card(on: l.perp, title: "Perps", set: { v in model.liveCenter.update { $0.perp = v } }) {
                level(.distFirst, l, on: l.perp)
                level(.distSecond, l, on: l.perp)
            }
            card(on: l.predict, title: "Predict", set: { v in model.liveCenter.update { $0.predict = v } }) {
                level(.leadHours, l, on: l.predict)
                level(.redeemDays, l, on: l.predict)
            }
        }
        .foregroundStyle(X.ink)
        .sensoryFeedback(.selection, trigger: l)
    }

    func card<C: View>(on: Bool, title: String, set: @escaping (Bool) -> Void, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { on }, set: { v in withAnimation(X.fade) { set(v) } })) {
                Text(title).font(.x(.title))
            }
            .tint(X.accent)
            .frame(minHeight: 31)
            c()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .raised(16, small: true)
    }

    func level(_ k: LiveLevel, _ l: LiveLevels, on: Bool) -> some View {
        HStack(spacing: 8) {
            Text(k.name).font(.x(.body, .regular)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            StepPick(value: l.label(k), step: { d in model.liveCenter.update { $0.step(k, d) } }, by: 1, width: 84)
                .fixedSize()
        }
        .frame(height: 32)
        .disabled(!on)
        .opacity(on ? 1 : 0.4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(k.name)
        .accessibilityValue(l.label(k))
        .accessibilityAdjustableAction { d in model.liveCenter.update { $0.step(k, d == .increment ? 1 : -1) } }
    }
}
