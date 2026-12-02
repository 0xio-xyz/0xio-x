import SwiftUI
import XKit

struct TestTag: View {
    var small = false
    var body: some View {
        #if BETA
        Text("Test")
            .font(.x(small ? 11 : 12, .bold))
            .foregroundStyle(X.muted)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(X.muted, lineWidth: 1.5))
            .fixedSize()
            .accessibilityLabel("Test data")
        #else
        EmptyView()
        #endif
    }
}

extension MoneyAction {
    var onTestEngine: Bool {
        switch self {
        case .cash, .cashOut, .shield, .exportWallet: false
        default: true
        }
    }
}
