import SwiftUI

/// 三 Tab 骨架：工作台（高频检测主链路）/ 历史 / 设置，各持独立 NavigationStack。
/// 存储降级模式（磁盘不可用→内存容器）时顶部固定警告横幅。
struct RootTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        TabView {
            WorkbenchView()
                .tabItem { Label("tab.workbench", systemImage: "checklist") }
            HistoryView()
                .tabItem { Label("tab.history", systemImage: "clock.arrow.circlepath") }
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !appState.isPersistentStoreAvailable {
                Text("storage.fallbackBanner")
                    .font(.footnote.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(AppTheme.ng)
            }
        }
    }
}
