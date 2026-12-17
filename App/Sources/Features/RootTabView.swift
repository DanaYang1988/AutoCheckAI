import SwiftUI

/// 三 Tab 骨架：工作台（高频检测主链路）/ 历史 / 设置，各持独立 NavigationStack。
struct RootTabView: View {
    var body: some View {
        TabView {
            WorkbenchView()
                .tabItem { Label("tab.workbench", systemImage: "checklist") }
            HistoryView()
                .tabItem { Label("tab.history", systemImage: "clock.arrow.circlepath") }
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gearshape") }
        }
    }
}
