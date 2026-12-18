import SwiftUI

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1000, minHeight: 640)
                // 界面出现后再登记通知代理并申请权限：在 App.init() 阶段申请太早，
                // 系统不会弹授权框，授权会一直停在「未决定」，通知会被静默丢弃。
                .task { Notifier.shared.prepare() }
        }
        .defaultSize(width: 1360, height: 860)
        .windowToolbarStyle(.unified)
    }
}
