import SwiftUI
import XKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    #if DEBUG
    @State private var launching = !ProcessInfo.processInfo.arguments.contains("-XScene")
    @State private var contentScale: CGFloat = ProcessInfo.processInfo.arguments.contains("-XScene") ? 1 : 1.1
    #else
    @State private var launching = true
    @State private var contentScale: CGFloat = 1.1
    #endif

    var body: some View {
        ZStack {
            X.paper.ignoresSafeArea()
            Group {
                switch model.phase {
                case .main: MainView().transition(.opacity)
                case .auth: LoginView().transition(.opacity)
                case .launch: if launching { Color.clear } else { LoginView().transition(.opacity) }
                }
            }
            .scaleEffect(contentScale)
            #if DEBUG
            .frame(width: DebugScene.arg("-XWidth").flatMap(Double.init).map { CGFloat($0) })
            #endif
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-XLivePreview"), model.phase == .main { LivePreview() }
            #endif
            if launching {
                LaunchView(ready: { model.phase != .launch }, reveal: {
                    withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.84)) { contentScale = 1 }
                }, done: {
                    launching = false
                    if model.phase == .launch { model.phase = .auth }
                })
            }
        }
        .animation(X.fade, value: model.phase)
        .preferredColorScheme(.light)
    }
}
