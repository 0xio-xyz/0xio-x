import SwiftUI
import UIKit
import XKit

struct AppTile: View {
    var size: CGFloat
    var radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(X.inkGradient)
            .frame(width: size, height: size)
            .overlay(MarkView(size: size * 0.58, color: X.paper))
            .accessibilityHidden(true)
    }
}

final class IslandWindow: UIWindow {
    var hot: CGRect = .zero
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        hot.contains(point) ? super.hitTest(point, with: event) : nil
    }
}

@MainActor
enum IslandHost {
    static var window: IslandWindow?

    static func install(_ model: AppModel) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = IslandWindow(windowScene: scene)
        w.frame = scene.coordinateSpace.bounds
        let host = UIHostingController(rootView: IslandOverlay { [weak w] in w?.hot = $0 }.environment(model))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        w.rootViewController = host
        host.view.frame = w.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        w.windowLevel = .normal + 1
        w.backgroundColor = .clear
        w.isHidden = false
        window = w
    }

    static var mainTop: CGFloat {
        let scene = window?.windowScene ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.filter { !($0 is IslandWindow) }.map(\.safeAreaInsets.top).max() ?? 0
    }
}

struct IslandOverlay: View {
    let hot: (CGRect) -> Void
    @Environment(AppModel.self) private var model

    enum Mode: Equatable { case hidden, open }

    var body: some View {
        GeometryReader { g in
            let top = max(g.safeAreaInsets.top, IslandHost.mainTop), w = g.size.width, island = top >= 59
            let alert = model.phase == .main ? model.alerts.island : nil
            let mode: Mode = alert != nil ? .open : .hidden
            let openH: CGFloat = island ? 88 : 64
            let size = mode == .open ? CGSize(width: max(124, w - 24), height: openH) : CGSize(width: 124, height: island ? 37 : 0)
            let y: CGFloat = island ? 11 : top + 6
            ZStack {
                if let a = alert {
                    HStack(spacing: 12) {
                        if case let .moodExtreme(v) = a.event {
                            MoodArc(value: Double(v), dots: 11, dot: 9, dark: true).frame(width: 30)
                        } else {
                            AppTile(size: 28, radius: 7)
                        }
                        Text(a.event.title).font(.x(15, .bold)).foregroundStyle(X.paper).lineLimit(1).multilineTextAlignment(.center).frame(maxWidth: .infinity, alignment: .center)
                        Text(a.event.islandValue).font(.x(15, .bold)).foregroundStyle(X.islandValue).monospacedDigit().fixedSize()
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 52)
                    .frame(width: size.width, height: openH, alignment: island ? .bottom : .center)
                    .transition(.opacity.animation(X.fade.delay(0.16)))
                    .id(a.id)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(Color.black, in: RoundedRectangle(cornerRadius: mode == .open ? 30 : 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: mode == .open ? 30 : 18, style: .continuous))
            .opacity(island || mode == .open ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture {
                if let a = alert { model.openAlert(a.event) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .padding(.top, y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .animation(X.island, value: mode)
            .statusBarHidden(island && mode == .open)
            .onChange(of: mode, initial: true) { _, m in
                hot(m == .hidden ? .zero : CGRect(x: (w - size.width) / 2, y: y, width: size.width, height: size.height))
            }
        }
    }
}

extension X {
    static let islandValue = Color(hex: 0x8EA2FF)
}
