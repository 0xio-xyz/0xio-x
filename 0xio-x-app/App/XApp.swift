import SwiftUI

@main
struct XApp: App {
    @UIApplicationDelegateAdaptor(XAppDelegate.self) private var delegate
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    #if DEBUG
                    Task { await DebugScene.probeIfAsked(model) }
                    Task { await DebugScene.alertDemo(model) }
                    #endif
                    await model.start()
                    #if DEBUG
                    await DebugScene.apply(to: model)
                    #endif
                }
                .onAppear { IslandHost.install(model) }
                .onOpenURL { model.open($0) }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.alerts.becameActive(); model.watchRisk(); if model.phase == .main { model.lock.active() } }
            if p == .background { BackgroundRefresh.schedule(); model.lock.background() }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) {
            BackgroundRefresh.schedule()
            await model.refreshInBackground()
        }
    }
}
