import SwiftUI
import XKit

struct NotificationsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.alerts.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Button { model.pop() } label: {
                        XIcon(name: .back, size: 22).frame(width: 40, height: 40)
                    }
                    .pressable(0.9)
                    .accessibilityLabel("Back")
                    Text("Profile").font(.x(.title))
                }
                .frame(height: 44)
                .padding(.leading, -8)
                Text("Notifications").font(.x(.display)).tracking(-0.3).frame(height: 38).padding(.top, 6).padding(.bottom, 12)
                SignalAlerts().padding(.bottom, 22)
                TradeAlerts().padding(.bottom, 22)
                if model.alerts.permission == .denied {
                    Button { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } } label: {
                        row("Off in Settings", "Open", on: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 22)
                }
                VStack(spacing: 8) {
                    ForEach(AlertCategory.listed, id: \.self) { c in
                        Button { withAnimation(X.fade) { model.alerts.update { $0.toggle(c) } } } label: {
                            row(c.label, s.isOn(c) ? "On" : "Off", on: s.isOn(c), ink: c == .risk)
                        }
                        .buttonStyle(RowPress())
                        .accessibilityAddTraits(.isToggle)
                        .accessibilityValue(s.isOn(c) ? "On" : "Off")
                    }
                }
                .padding(.bottom, 22)
                if s.isOn(.price) {
                    label("Price alerts")
                    PriceLevels().padding(.bottom, 22)
                }
                label("Lock screen")
                VStack(spacing: 8) {
                    Button { withAnimation(X.fade) { model.alerts.update { $0.showAmounts.toggle() } } } label: {
                        row("Show amounts", s.showAmounts ? "On" : "Off", on: s.showAmounts)
                    }
                    .buttonStyle(RowPress())
                    .accessibilityAddTraits(.isToggle)
                    if AppConfig.privacyEnabled { row("Private moves", "Never", on: false) }
                }
                .padding(.bottom, 22)
                label("Quiet hours")
                QuietHours()
                Color.clear.frame(height: 40)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
        .scrollIndicators(.hidden)
        #if DEBUG
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
        #endif
        .background(X.paper)
        .sensoryFeedback(.selection, trigger: s)
    }

    func label(_ t: String) -> some View {
        Text(t).font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 20).padding(.horizontal, 4).padding(.bottom, 10)
    }

    func row(_ title: String, _ value: String, on: Bool, ink: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.x(.body, .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            Text(value).font(.x(.value)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(on ? (ink ? X.paper : X.ink) : X.muted)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background {
            if on && ink { InkShape(radius: 18) } else if on { RaisedShape(radius: 18, small: true) } else { WellShape(radius: 18) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(X.press, value: configuration.isPressed)
    }
}
