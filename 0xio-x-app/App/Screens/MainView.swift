import SwiftUI
import XKit

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            ZStack {
                HomeView().opacity(model.tab == .home ? 1 : 0).allowsHitTesting(model.tab == .home)
                TradeTabView().opacity(model.tab == .trade ? 1 : 0).allowsHitTesting(model.tab == .trade)
                PredictView().opacity(model.tab == .predict ? 1 : 0).allowsHitTesting(model.tab == .predict)
                LendView().opacity(model.tab == .lend ? 1 : 0).allowsHitTesting(model.tab == .lend)
                ProfileView().opacity(model.tab == .profile ? 1 : 0).allowsHitTesting(model.tab == .profile)
            }
            .animation(X.fade, value: model.tab)
            .overlay(alignment: .top) { StatusBacking() }
            .allowsHitTesting(model.pushes.isEmpty)
            .accessibilityHidden(!model.pushes.isEmpty)

            ForEach(Array(model.pushes.enumerated()), id: \.offset) { i, p in
                Group {
                    switch p {
                    case .perp(let s): PerpView(symbol: s)
                    case .notifications: NotificationsView()
                    case .lendPositions: LendPositionsView()
                    case .lendMarket(let s): LendMarketView(symbol: s)
                    case .predictMarket(let id): PredictMarketView(id: id)
                    case .predictResult: PredictResultView()
                    case .predictSearch: PredictSearchView()
                    case .worldMarket(let t): WorldMarketView(ticker: t)
                    case .lendResult: LendResultView()
                    case .transferIn: TransferInView()
                    }
                }
                .background(X.paper.ignoresSafeArea())
                .overlay(alignment: .top) { StatusBacking() }
                .edgeSwipeBack { model.popNow() }
                .zIndex(Double(i + 1))
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 40)), removal: .opacity.combined(with: .offset(x: 40))))
            }

            VStack {
                Spacer()
                TabBar(tab: $model.tab)
                    .offset(y: model.pushes.isEmpty ? 0 : 130)
                    .opacity(model.pushes.isEmpty ? 1 : 0)
                    .animation(X.sheetMove, value: model.pushes.isEmpty)
            }
            .ignoresSafeArea(.keyboard)
        }
        #if DEBUG
        .overlay { if let g = DebugScene.arg("-XGallery") { if g.hasPrefix("trade-") { TradeGallery(kind: g) } else { SignalGallery(kind: g) } } }
        .overlay {
            if let p = DragDemo.state.point {
                GeometryReader { g in
                    Circle().stroke(Color.red, lineWidth: 3).frame(width: 30, height: 30).position(x: p.x - g.frame(in: .global).minX, y: p.y - g.frame(in: .global).minY)
                }
                .allowsHitTesting(false)
                .ignoresSafeArea()
            }
        }
        #endif
        .sheet(item: $model.sheet) { route in
            SheetHost(route: route)
                .presentationDetents(route.isChooser ? [.height(360)] : route.isMargin ? [.height(250)] : route.isPick ? [.medium] : route.isLendInfo ? [.height(model.lendInfoHeight)] : route.isPredict ? [.height(model.predictSheetHeight)] : route.isCashTiles ? [.height(UIScreen.main.bounds.height < 700 ? 222 : 240)] : route.isCashSoon ? [.height(340)] : [.large])
                .presentationDragIndicator(route.isLendInfo ? .visible : .hidden)
                .presentationCornerRadius(38)
                .presentationBackground(X.sheet)
                .environment(model)
        }
    }
}

struct StatusBacking: View {
    var body: some View {
        Color.clear.frame(height: 0).frame(maxWidth: .infinity)
            .background(X.paper.ignoresSafeArea(edges: .top))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension SheetRoute {
    var isChooser: Bool { if case .chooser = self { true } else { false } }
    var isMargin: Bool { if case .margin = self { true } else { false } }
    var isPick: Bool { if case .collateralPick = self { true } else { false } }
    var isLendInfo: Bool { if case .lendInfo = self { true } else { false } }
    var isCashSoon: Bool { self == .cashSoon || (!AppConfig.onRampLive && self == .cashOut) }
    var isCashTiles: Bool { !AppConfig.onRampLive && self == .cash }
    var isPredict: Bool { switch self { case .predict, .predictClaim, .predictTrade, .predictRedeem, .predictList, .worldTrade: true; default: false } }
}

struct TabBar: View {
    @Binding var tab: Tab
    @State private var dragX: CGFloat?
    @State private var preview: Tab?
    @State private var settleX: CGFloat?

    let items: [(Tab, String, IconName)] = [(.home, "Home", .home), (.trade, "Trade", .trade), (.predict, "Predict", .predict), (.lend, "Lend", .lend), (.profile, "Profile", .you)]
    let barW: CGFloat = 340

    var itemW: CGFloat { (barW - 8) / CGFloat(items.count) }
    func x(of t: Tab) -> CGFloat { CGFloat(t.rawValue) * itemW }
    var shown: Tab { preview ?? tab }
    func under(_ fingerX: CGFloat) -> CGFloat { min(max(0, fingerX - 4 - itemW / 2), x(of: .profile)) }

    var body: some View {
        ZStack(alignment: .leading) {
            InkShape(radius: 27)
                .frame(width: itemW)
                .offset(x: dragX ?? settleX ?? x(of: tab))
            TabItems(items: items, shown: shown, tab: tab) { t in withAnimation(X.tabSpring) { tab = t } }
                .equatable()
        }
        .padding(4)
        .frame(width: barW, height: 62)
        .background {
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().fill(X.raise.opacity(0.72)))
                .overlay(Capsule().strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.75), location: 0), .init(color: .white.opacity(0), location: 0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: X.shadow.opacity(0.06), radius: 0.5, y: 1)
                .shadow(color: X.shadow.opacity(0.22), radius: 15, y: 12)
        }
        .contentShape(Capsule())
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { v in
                    if dragX == nil && settleX == nil {
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        withAnimation(X.tabGrab) { dragX = under(v.location.x) }
                    } else {
                        dragX = under(v.location.x)
                    }
                    let p = Tab(rawValue: Int(((dragX ?? 0) / itemW).rounded())) ?? tab
                    if p != preview { preview = p }
                }
                .onEnded { v in
                    guard let dx = dragX else { return }
                    let flick = v.predictedEndLocation.x - v.location.x
                    var i = Int((dx / itemW).rounded())
                    if abs(flick) > itemW * 0.6 { i += flick > 0 ? 1 : -1 }
                    let target = Tab(rawValue: min(items.count - 1, max(0, i))) ?? tab
                    settleX = dx
                    dragX = nil
                    preview = nil
                    withAnimation(X.tabSpring) { tab = target; settleX = nil }
                }
        )
        .padding(.bottom, 6)
        .sensoryFeedback(.selection, trigger: shown)
        .onAppear {
            #if DEBUG
            if let f = DebugGesture.value("-XTabDrag") {
                let nx = CGFloat(f) * itemW
                dragX = nx
                preview = Tab(rawValue: Int(CGFloat(f).rounded()))
                if DebugGesture.value("-XTabRelease") != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        let target = Tab(rawValue: Int((nx / itemW).rounded())) ?? tab
                        settleX = nx; dragX = nil; preview = nil
                        withAnimation(X.tabSpring) { tab = target; settleX = nil }
                    }
                }
            }
            #endif
        }
    }

}

struct TabItems: View, Equatable {
    let items: [(Tab, String, IconName)]
    let shown: Tab
    let tab: Tab
    let select: (Tab) -> Void

    static func == (a: TabItems, b: TabItems) -> Bool { a.shown == b.shown && a.tab == b.tab }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in tabItem(item.0, item.1, item.2) }
        }
    }

    func tabItem(_ t: Tab, _ label: String, _ icon: IconName) -> some View {
        let on = shown == t
        return Button {
            select(t)
        } label: {
            VStack(spacing: 2) {
                XIcon(name: icon, size: 22, color: on ? X.paper : X.muted)
                Text(label).font(.x(.caption))
            }
            .foregroundStyle(on ? X.paper : X.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if on {
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 0.6).frame(width: 3, height: 3)
                        RoundedRectangle(cornerRadius: 0.6).frame(width: 3, height: 3)
                    }
                    .foregroundStyle(X.paper)
                    .padding(.bottom, 4)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(tab == t ? .isSelected : [])
    }
}

struct PracticeMark: View {
    var size: CGFloat = 18
    var color: Color = X.ink
    var body: some View {
        XIcon(name: .practice, size: size, color: color)
            .accessibilityElement()
            .accessibilityLabel("Practice, not real money")
    }
}
