import SwiftUI
import XKit

struct EntryStage: View {
    let title: String
    @Binding var text: String
    let keyboard: UIKeyboardType
    let content: UITextContentType
    let ok: Bool
    let busy: Bool
    let error: String?
    let back: () -> Void
    let go: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.x(22, .heavy)).tracking(-0.4).frame(height: 30)
            TextField("", text: $text, prompt: Text("Email").foregroundStyle(X.muted))
                .font(.x(19, .semibold))
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .tint(X.accent)
                .focused($focused)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .well(18)
                .padding(.top, 16)
                .submitLabel(.continue)
                .onSubmit { if ok { go() } }
            Text(error ?? " ").font(.x(15, .bold)).foregroundStyle(X.down).frame(height: 24).opacity(error == nil ? 0 : 1).lineLimit(1).minimumScaleFactor(0.7)
            PrimaryButton(title: "Continue", enabled: ok && !busy, height: 52, action: go)
        }
        .padding(.horizontal, 20)
        .onAppear { focused = true }
    }
}

struct CodeEntry: View {
    let contact: String
    @Binding var code: String
    let error: LoginView.CodeError?
    let verifying: Int
    let resendAt: Date
    let shake: Int
    let back: () -> Void
    let resend: () -> Void
    let submit: () -> Void
    @FocusState private var focused: Bool
    @State private var shakeX: CGFloat = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(resendAt.timeIntervalSince(ctx.date).rounded(.up)))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    BackButton(action: back).padding(.leading, -12)
                    Text("Enter the code").font(.x(22, .heavy)).tracking(-0.4)
                }
                .frame(height: 30)
                Text(contact).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.middle).frame(height: 22)
                ZStack {
                    TextField("", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($focused)
                        .opacity(0.02)
                        .onChange(of: code) { _, v in
                            let d = String(v.filter(\.isNumber).prefix(6))
                            if d != v { code = d }
                            if d.count == 6 && error != .expired { submit() }
                        }
                    HStack(spacing: 8) {
                        ForEach(0..<6, id: \.self) { i in
                            let ch = i < code.count ? String(Array(code)[i]) : ""
                            Text(ch)
                                .font(.x(28, .bold))
                                .foregroundStyle(error == .expired ? X.dim : X.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .well(14)
                                .overlay {
                                    if i == code.count && focused && error != .expired { MarkDots(color: X.accent) }
                                }
                                .contentTransition(.numericText())
                        }
                    }
                    .offset(x: shakeX)
                    .onTapGesture { focused = true }
                }
                .padding(.top, 14)
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2).fill(dotColor(i)).frame(width: 8, height: 8)
                        }
                    }
                    Text(status).font(.x(15, .bold)).foregroundStyle(error == nil ? X.muted : X.down)
                    Spacer()
                    if error == .expired || left == 0 {
                        Button(action: { if left == 0 { resend() } }) {
                            Text(left > 0 ? "Resend in 0:" + String(format: "%02d", left) : "Resend")
                                .font(.x(14, .heavy)).monospacedDigit()
                                .foregroundStyle(left > 0 ? X.muted : X.ink)
                                .padding(.horizontal, 12).frame(height: 30)
                        }
                        .buttonStyle(DepthPress(radius: 15))
                        .disabled(left > 0)
                    }
                }
                .frame(height: 28)
                .padding(.top, 14)
            }
            .padding(.horizontal, 20)
        }
        .onAppear { focused = true }
        .onChange(of: shake) { _, _ in
            withAnimation(.linear(duration: 0.08).repeatCount(5, autoreverses: true)) { shakeX = 8 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { shakeX = 0 }
        }
        .sensoryFeedback(.error, trigger: shake)
    }

    var status: String {
        if let e = error { return e == .wrong ? "Wrong code" : "Code expired" }
        return verifying == 0 ? "" : verifying < 3 ? "Checking code" : "Signed in"
    }

    func dotColor(_ i: Int) -> Color {
        if error != nil { return X.down }
        if verifying == 3 || verifying > i + 1 { return X.ink }
        return verifying == i + 1 ? X.accent : X.off
    }
}

struct MakingWallet: View {
    let steps: [String]
    let index: Int
    let series: [Double]

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                FaceGlyph(size: 64).opacity(index == 3 ? 1 : 0).frame(height: 80).padding(.top, 50)
                Spacer().frame(height: 50)
                let prog = min(1, max(0, Double(index - 1) / Double(max(1, steps.count))))
                DotColumnsView(series: series.enumerated().map { i, v in Double(i + 1) / Double(max(1, series.count)) <= prog ? v : (series.min() ?? 0) }, rows: 12, lit: .ink)
                    .padding(.horizontal, 20)
                    .animation(.linear(duration: 0.38), value: index)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        let st: Quad.State = index > i + 1 ? .done : index == i + 1 ? .now : .off
                        HStack(spacing: 14) {
                            Quad(state: st)
                            Text(s).font(.x(17, .bold)).foregroundStyle(st == .off ? X.dim : X.ink)
                        }
                        .frame(height: 48)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 30)
                Spacer()
            }
            .frame(width: geo.size.width)
        }
    }
}
